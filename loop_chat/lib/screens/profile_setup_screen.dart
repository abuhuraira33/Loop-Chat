import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../chat_store.dart';
import '../services/errors.dart';
import '../widgets/profile_fields.dart';
import '../widgets/shared.dart';

class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key, required this.store});

  final ChatStore store;

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _bio = TextEditingController();
  late Uint8List? _photo = widget.store.profilePhoto;
  bool _picking = false;
  bool _saving = false;
  String? _error;

  bool get _busy => _picking || _saving || widget.store.signingOut;

  Future<void> _choosePhoto() async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 256,
        maxHeight: 256,
        imageQuality: 80,
        requestFullMetadata: false,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 256 * 1024) {
        if (mounted) setState(() => _error = 'Choose a smaller photo.');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        setState(() => _error = 'Could not open this photo.');
        return;
      }
      setState(() => _photo = bytes);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the photo picker.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.completeProfile(_name.text, _bio.text, _photo);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = serviceError(
            error,
            'Could not save your profile. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _signOut() async {
    if (_busy) return;
    try {
      await widget.store.signOut();
    } catch (error) {
      if (mounted) {
        setState(() => _error = serviceError(error, 'Could not sign out.'));
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final photo = _photo;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Profile Setup',
                      style: theme.textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: PersonAvatar(
                        name: 'Loop Chat',
                        color: theme.colorScheme.primaryContainer,
                        radius: 40,
                        photo: photo == null ? null : MemoryImage(photo),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          TextButton.icon(
                            onPressed: _busy ? null : _choosePhoto,
                            icon: const Icon(Icons.photo_library_outlined),
                            label: Text(
                              _picking ? 'Opening photos…' : 'Choose photo',
                            ),
                          ),
                          if (photo != null)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => setState(() => _photo = null),
                              child: const Text('Remove photo'),
                            ),
                        ],
                      ),
                    ),
                    const Text(
                      'Your photo is shared with your Loop contacts.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    ProfileFields(name: _name, bio: _bio, enabled: !_busy),
                    if (_error case final error?) ...[
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      key: const Key('save-profile'),
                      onPressed: _busy ? null : _save,
                      child: Text(_saving ? 'Saving profile…' : 'Save profile'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _signOut,
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
