import assert from 'node:assert/strict';
import { test } from 'node:test';

const host = process.env.FIRESTORE_EMULATOR_HOST;
if (!host) throw new Error('Run these tests with the Firebase Firestore emulator.');
const project = 'demo-loop-chat';
const database = `projects/${project}/databases/(default)/documents`;
const base = `http://${host}/v1/${database}`;

const alice = { uid: 'A_alice', phone: '+923001234567' };
const bob = { uid: 'z_bob', phone: '+923001234568' };
const eve = { uid: 'eve', phone: '+923001234569' };
const firstChat = 'chats/A_alice~z_bob';
const newUser = { uid: 'new_user', phone: '+923001234570' };

function credentials(user) {
  if (!user) return {};
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const iat = Math.floor(Date.now() / 1000);
  const header = encode({ alg: 'none', typ: 'JWT' });
  const payload = encode({
    aud: project, iss: `https://securetoken.google.com/${project}`, iat, exp: iat + 3600,
    sub: user.uid, user_id: user.uid, phone_number: user.phone,
    firebase: { sign_in_provider: 'phone', identities: { phone: [user.phone] } },
  });
  return { authorization: `Bearer ${header}.${payload}.` };
}

async function request(user, path, { method = 'GET', body } = {}) {
  return fetch(`${base}${path}`, {
    method,
    headers: { ...credentials(user), 'content-type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
}

async function status(response, expected) {
  const data = await response.json();
  assert.equal(response.status, expected, data.error?.message);
  return data;
}

function write(path, values, { timestamps = [], merge = false } = {}) {
  const fields = Object.fromEntries(Object.entries(values).map(([key, value]) => [
    key, Array.isArray(value)
      ? { arrayValue: { values: value.map((part) => ({ stringValue: part })) } }
      : value === null ? { nullValue: null }
      : typeof value === 'boolean' ? { booleanValue: value } : { stringValue: value },
  ]));
  return {
    update: { name: `${database}/${path}`, fields },
    ...(merge ? { updateMask: { fieldPaths: Object.keys(values) } } : {}),
    updateTransforms: timestamps.map((fieldPath) => ({ fieldPath, setToServerValue: 'REQUEST_TIME' })),
  };
}

const commit = (user, ...writes) => request(user, ':commit', { method: 'POST', body: { writes } });

function register(user) {
  return commit(user,
    write(`profiles/${user.uid}`, { displayName: user.uid, bio: '', photoUrl: '' }),
    write(`users/${user.uid}`, { uid: user.uid, phoneNumber: user.phone }, { timestamps: ['createdAt', 'lastSeen'] }),
    write(`phoneDirectory/${user.phone}`, { uid: user.uid, displayName: user.uid }),
  );
}

test('first sign-in can register privately and publish the profile in a later batch', async () => {
  await status(await commit(newUser,
    write(`users/${newUser.uid}`, { uid: newUser.uid, phoneNumber: newUser.phone }, { timestamps: ['createdAt', 'lastSeen'] }),
  ), 200);
  await status(await request(newUser, `/profiles/${newUser.uid}`), 404);
  await status(await request(newUser, `/phoneDirectory/${newUser.phone}`), 404);

  const profile = write(`profiles/${newUser.uid}`, { displayName: 'New User', bio: '', photoUrl: '' });
  const directory = write(`phoneDirectory/${newUser.phone}`, { uid: newUser.uid, displayName: 'New User' });
  await status(await commit(newUser, directory), 403);
  await status(await commit(newUser, profile, directory), 200);
  const saved = await status(await request(newUser, `/profiles/${newUser.uid}`), 200);
  const entry = await status(await request(newUser, `/phoneDirectory/${newUser.phone}`), 200);
  assert.equal(saved.fields.displayName.stringValue, 'New User');
  assert.equal(entry.fields.displayName.stringValue, 'New User');
});

function send(user, peer, chat, id, { create = false, sender = user.uid, text = id } = {}) {
  return commit(user,
    write(`${chat}/messages/${id}`, {
      senderId: sender, receiverId: peer.uid, text, messageType: 'text', isRead: false,
    }, { timestamps: ['createdAt'] }),
    write(chat, {
      ...(create ? { participants: [user.uid, peer.uid].sort() } : {}),
      lastMessage: text, lastMessageId: id, lastSenderId: sender, lastMessageRead: false,
    }, { timestamps: create ? ['createdAt', 'updatedAt', 'lastMessageTime'] : ['updatedAt', 'lastMessageTime'], merge: !create }),
  );
}

function query(user, uid, collectionId = 'chats') {
  return request(user, ':runQuery', {
    method: 'POST',
    body: { structuredQuery: {
      from: [{ collectionId }],
      where: { fieldFilter: { field: { fieldPath: 'participants' }, op: 'ARRAY_CONTAINS', value: { stringValue: uid } } },
    } },
  });
}

const requestPath = (first, second) => `friendRequests/${[first.uid, second.uid].sort().join('~')}`;

function sendFriendRequest(sender, receiver, actor = sender, overrides = {}, path = requestPath(sender, receiver)) {
  return commit(actor, write(path, {
    participants: [sender.uid, receiver.uid].sort(),
    senderId: sender.uid, receiverId: receiver.uid, status: 'pending',
    senderName: sender.uid, receiverName: receiver.uid, respondedAt: null, ...overrides,
  }, { timestamps: ['createdAt'] }));
}

function respond(actor, path, value, extra = {}) {
  return commit(actor, write(path, { status: value, ...extra }, { merge: true, timestamps: ['respondedAt'] }));
}

async function seedRejectionTime(path, time) {
  // Only the emulator fixture can backdate a rejection. Client writes use rules.
  const response = await fetch(`${base}/${path}?updateMask.fieldPaths=respondedAt`, {
    method: 'PATCH',
    headers: { authorization: 'Bearer owner', 'content-type': 'application/json' },
    body: JSON.stringify({ fields: { respondedAt: { timestampValue: time.toISOString() } } }),
  });
  await status(response, 200);
}

test('friend requests are private, canonical and can only be answered by the receiver', async () => {
  const sender = { uid: 'friend_a', phone: '+923001234571' };
  const receiver = { uid: 'friend_b', phone: '+923001234572' };
  const outside = { uid: 'friend_c', phone: '+923001234573' };
  for (const user of [sender, receiver, outside]) await status(await register(user), 200);
  const path = requestPath(sender, receiver);

  await status(await request(sender, `/${path}`), 404);
  await status(await request(outside, `/${path}`), 403);
  await status(await sendFriendRequest(sender, sender), 403);
  await status(await sendFriendRequest(sender, { uid: 'no_profile' }), 403);
  await status(await sendFriendRequest(sender, receiver, outside), 403);
  await status(await sendFriendRequest(sender, receiver, sender, { senderName: 'Spoofed' }), 403);
  await status(await sendFriendRequest(sender, receiver, sender, { phone: sender.phone }), 403);
  await status(await sendFriendRequest(sender, receiver, sender, {}, 'friendRequests/friend_b~friend_a'), 403);
  const senderPhotoUrl = 'https://example.test/profile.png';
  await status(await commit(sender, write(`profiles/${sender.uid}`, { photoUrl: senderPhotoUrl }, { merge: true })), 200);
  await status(await sendFriendRequest(sender, receiver, sender, { senderPhotoUrl: 'https://example.test/other.png' }), 403);
  await status(await sendFriendRequest(sender, receiver, sender, { senderPhotoUrl }), 200);
  await status(await sendFriendRequest(sender, receiver), 403);
  await status(await sendFriendRequest(receiver, sender), 403);

  const incoming = await status(await query(receiver, receiver.uid, 'friendRequests'), 200);
  assert.equal(incoming.find(({ document }) => document?.name.endsWith(path)).document.fields.status.stringValue, 'pending');
  assert.equal(incoming.find(({ document }) => document?.name.endsWith(path)).document.fields.senderPhotoUrl.stringValue, senderPhotoUrl);
  await status(await query(outside, receiver.uid, 'friendRequests'), 403);
  await status(await request(outside, `/${path}`), 403);
  await status(await request(receiver, `/profiles/${sender.uid}`), 403);
  await status(await respond(sender, path, 'accepted'), 403);
  await status(await respond(sender, path, 'rejected'), 403);
  await status(await respond(outside, path, 'accepted'), 403);
  await status(await respond(receiver, path, 'accepted', { senderName: 'Changed' }), 403);
  await status(await respond(receiver, path, 'accepted', { senderPhotoUrl: '' }), 403);
  await status(await respond(receiver, path, 'accepted'), 200);

  for (const [viewer, peer] of [[sender, receiver], [receiver, sender]]) {
    const rows = await status(await query(viewer, viewer.uid, 'friendRequests'), 200);
    assert.equal(rows.find(({ document }) => document?.name.endsWith(path)).document.fields.status.stringValue, 'accepted');
    await status(await request(viewer, `/profiles/${peer.uid}`), 200);
    await status(await request(viewer, `/users/${peer.uid}`), 403);
  }
  await status(await respond(receiver, path, 'pending'), 403);
  await status(await request(receiver, `/${path}`, { method: 'DELETE' }), 403);
});

test('one request per pair, with a seven-day cooldown in both directions', async () => {
  const first = { uid: 'parallel_a', phone: '+923001234574' };
  const second = { uid: 'parallel_b', phone: '+923001234575' };
  for (const user of [first, second]) await status(await register(user), 200);
  const responses = await Promise.all([
    sendFriendRequest(first, second),
    sendFriendRequest(second, first),
  ]);
  assert.deepEqual(responses.map((response) => response.status).sort(), [200, 403]);
  const path = requestPath(first, second);
  const pending = await status(await request(first, `/${path}`), 200);
  const receiver = pending.fields.receiverId.stringValue === first.uid ? first : second;
  const sender = receiver.uid === first.uid ? second : first;
  await status(await respond(receiver, path, 'rejected'), 200);
  const rejected = await status(await request(second, `/${path}`), 200);
  assert.equal(rejected.fields.status.stringValue, 'rejected');
  assert.ok(rejected.fields.respondedAt.timestampValue);
  await status(await respond(receiver, path, 'accepted'), 403);
  await status(await commit(receiver, write(path, { respondedAt: 'backdated' }, { merge: true })), 403);

  const sevenDays = 7 * 24 * 60 * 60 * 1000;
  const margin = 5 * 60 * 1000;
  await seedRejectionTime(path, new Date(Date.now() - sevenDays + margin));
  await status(await sendFriendRequest(sender, receiver), 403);
  await status(await sendFriendRequest(receiver, sender), 403);

  await seedRejectionTime(path, new Date(Date.now() - sevenDays - margin));
  await status(await sendFriendRequest(receiver, sender), 200);
  const retried = await status(await request(first, `/${path}`), 200);
  assert.equal(retried.fields.senderId.stringValue, receiver.uid);
  assert.equal(retried.fields.status.stringValue, 'pending');
  assert.equal(retried.fields.respondedAt.nullValue, null);
  await status(await respond(receiver, path, 'accepted'), 403);
  await status(await respond(sender, path, 'rejected'), 200);
  await status(await sendFriendRequest(receiver, sender), 403);
  await seedRejectionTime(path, new Date(Date.now() - sevenDays - margin));
  await status(await sendFriendRequest(receiver, sender), 200);
});

test('push device documents are private and accept only a valid installation id', async () => {
  for (const user of [alice, bob]) await status(await register(user), 200);
  const fid = 'fid_alice_1';
  const path = `users/${alice.uid}/devices/${fid}`;
  const device = (extra = {}) => write(path, {
    fid, platform: 'android', ...extra,
  }, { timestamps: ['updatedAt'] });

  await status(await commit(bob, device()), 403);
  await status(await commit(alice, device({ fid: 'another_fid' })), 403);
  await status(await commit(alice, device({ platform: 'ios' })), 403);
  await status(await commit(alice, device({ extra: 'field' })), 403);
  await status(await commit(alice, device()), 200);
  await status(await request(alice, `/${path}`), 200);
  await status(await request(bob, `/${path}`), 403);
  await status(await commit(alice,
    write(path, { platform: 'android' }, { merge: true, timestamps: ['updatedAt'] }),
  ), 200);
  await status(await request(alice, `/${path}`, { method: 'DELETE' }), 200);
  await status(await request(alice, `/${path}`), 404);
});

test('registered accounts can trade messages while outsiders and invalid writes are denied', async () => {
  for (const user of [alice, bob, eve]) await status(await register(user), 200);

  const entry = await status(await request(alice, `/phoneDirectory/${bob.phone}`), 200);
  assert.deepEqual(Object.keys(entry.fields).sort(), ['displayName', 'uid']);
  await status(await request(null, `/phoneDirectory/${bob.phone}`), 403);
  await status(await request(alice, '/phoneDirectory'), 403);
  await status(await request(alice, `/users/${bob.uid}`), 403);
  await status(await request(alice, `/profiles/${bob.uid}`), 403);
  await status(await commit(alice, write(`profiles/${bob.uid}`, { bio: 'changed' }, { merge: true })), 403);
  await status(await commit(alice, write(`phoneDirectory/${bob.phone}`, { uid: alice.uid, displayName: alice.uid })), 403);

  await status(await request(alice, `/${firstChat}`), 404);
  await status(await request(eve, `/${firstChat}`), 403);
  await status(await send(alice, { uid: 'missing' }, 'chats/A_alice~missing', 'missing', { create: true }), 403);
  await status(await send(alice, bob, 'chats/z_bob~A_alice', 'wrong-id', { create: true }), 403);
  await status(await send(eve, bob, firstChat, 'spoofed', { create: true, sender: alice.uid }), 403);
  await status(await send(alice, bob, firstChat, 'blank', { create: true, text: '  \n  ' }), 403);
  await status(await send(alice, bob, firstChat, 'hello', { create: true }), 200);

  await status(await request(alice, `/profiles/${bob.uid}`), 200);
  await status(await request(eve, `/profiles/${bob.uid}`), 403);
  const listed = await status(await query(bob, bob.uid), 200);
  assert.ok(listed.some(({ document }) => document?.name.endsWith(firstChat)));
  await status(await query(eve, bob.uid), 403);
  await status(await request(eve, `/${firstChat}/messages`), 403);
  await status(await request(bob, `/${firstChat}/messages`), 200);
  await status(await send(bob, alice, firstChat, 'reply'), 200);
  const reply = await status(await request(alice, `/${firstChat}/messages/reply`), 200);
  assert.equal(reply.fields.senderId.stringValue, bob.uid);
  assert.equal(reply.fields.receiverId.stringValue, alice.uid);

  const receipt = write(`${firstChat}/messages/reply`, { isRead: true }, { merge: true });
  await status(await commit(bob, receipt), 403);
  await status(await commit(alice, receipt,
    write(firstChat, { lastMessageRead: true }, { merge: true }),
  ), 200);
  const summary = await status(await request(bob, `/${firstChat}`), 200);
  assert.equal(summary.fields.lastMessageRead.booleanValue, true);
  await status(await commit(alice, write(firstChat, { participants: [alice.uid, eve.uid] }, { merge: true })), 403);
  await status(await commit(alice, write(`${firstChat}/messages/reply`, { text: 'edited' }, { merge: true })), 403);
});
