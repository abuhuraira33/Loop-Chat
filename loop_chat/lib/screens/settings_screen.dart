import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../chat_store.dart';
import '../theme.dart';
import '../widgets/shared.dart';
import '../services/errors.dart';
import '../widgets/profile_fields.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.store});
  final ChatStore store;

  Future<void> _editProfile(BuildContext context) async {
    final result = await showDialog<(String, String, Uint8List?, bool)>(
      context: context,
      builder: (context) => _ProfileEditor(
        name: store.name,
        bio: store.bio,
        photoUrl: store.profilePhotoUrl,
        localPhoto: store.profilePhoto,
      ),
    );
    if (result == null || !context.mounted) return;
    try {
      await store.updateProfile(
        result.$1,
        result.$2,
        photo: result.$3,
        photoChanged: result.$4,
      );
    } catch (error) {
      if (context.mounted) {
        _showError(context, error, 'Could not save your profile.');
      }
    }
  }

  Future<void> _logout(BuildContext context) async {
    HapticFeedback.lightImpact();
    try {
      await store.signOut();
    } catch (error) {
      if (context.mounted) {
        _showError(context, error, 'Could not sign out. Try again.');
      }
    }
  }

  void _showError(BuildContext context, Object error, String fallback) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(serviceError(error, fallback))));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: Listenable.merge([store, store.preferences]),
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Your corner',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -.8,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'A little more you.',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: .4),
              borderRadius: BorderRadius.circular(26),
            ),
            child: Column(
              children: [
                PersonAvatar(
                  name: store.name,
                  photo: store.profilePhotoImage,
                  color: const Color(0xFFCFE5DE),
                  radius: 38,
                ),
                const SizedBox(height: 14),
                Text(
                  store.name,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(store.bio, textAlign: TextAlign.center),
                if (store.phoneNumber.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Chip(
                    avatar: const Icon(Icons.phone_rounded, size: 14),
                    label: Text(store.phoneNumber),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _editProfile(context),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit profile'),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red,
                        side: const BorderSide(color: Colors.red),
                      ),
                      onPressed: store.signingOut
                          ? null
                          : () => _logout(context),
                      icon: const Icon(Icons.logout_rounded, size: 16),
                      label: Text(
                        store.signingOut ? 'Signing out…' : 'Sign out',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          const Text(
            'PREFERENCES',
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 1.8,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.dark_mode_outlined),
            title: const Text('Dark appearance'),
            subtitle: const Text('A softer glow after hours.'),
            value: store.preferences.themeMode == ThemeMode.dark,
            onChanged: (val) {
              HapticFeedback.lightImpact();
              store.preferences.setDarkMode(val);
            },
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'THEME ACCENT',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.8,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final colorOption in AppThemeColor.values)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: colorOption.color,
                          radius: 8,
                        ),
                        label: Text(colorOption.label),
                        selected: store.preferences.accentColor == colorOption,
                        onSelected: (_) {
                          HapticFeedback.lightImpact();
                          store.preferences.setAccentColor(colorOption);
                        },
                        showCheckmark: false,
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              border: Border.all(color: colors.outlineVariant),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    LoopMark(size: 28),
                    SizedBox(width: 10),
                    Text(
                      'Loop Chat',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Spacer(),
                    Text('v1.0', style: TextStyle(fontSize: 11)),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Sign in with your phone number and find people you know in Loop Chat.',
                  style: TextStyle(
                    height: 1.6,
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({
    required this.name,
    required this.bio,
    required this.photoUrl,
    required this.localPhoto,
  });
  final String name;
  final String bio;
  final String photoUrl;
  final Uint8List? localPhoto;
  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late final _name = TextEditingController(text: widget.name);
  late final _bio = TextEditingController(text: widget.bio);
  final _form = GlobalKey<FormState>();
  Uint8List? _photo;
  bool _photoChanged = false;
  bool _picking = false;

  Future<void> _pickPhoto() async {
    setState(() => _picking = true);
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 256,
        maxHeight: 256,
        imageQuality: 80,
        requestFullMetadata: false,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 256 * 1024) return;
      setState(() {
        _photo = bytes;
        _photoChanged = true;
      });
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Make it yours'),
    content: SizedBox(
      width: 340,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            children: [
              CircleAvatar(
                radius: 34,
                foregroundImage: _photo != null
                    ? MemoryImage(_photo!)
                    : (widget.photoUrl.isNotEmpty
                          ? NetworkImage(widget.photoUrl)
                          : (widget.localPhoto == null
                                ? null
                                : MemoryImage(widget.localPhoto!))),
                child: const Icon(Icons.person),
              ),
              TextButton.icon(
                onPressed: _picking ? null : _pickPhoto,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(_picking ? 'Opening photos…' : 'Choose photo'),
              ),
              if (_photo != null ||
                  (!_photoChanged &&
                      (widget.photoUrl.isNotEmpty ||
                          widget.localPhoto != null)))
                TextButton(
                  onPressed: () => setState(() {
                    _photo = null;
                    _photoChanged = true;
                  }),
                  child: const Text('Remove photo'),
                ),
              ProfileFields(name: _name, bio: _bio),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            HapticFeedback.lightImpact();
            Navigator.pop(context, (
              _name.text,
              _bio.text,
              _photo,
              _photoChanged,
            ));
          }
        },
        child: const Text('Save'),
      ),
    ],
  );
}
