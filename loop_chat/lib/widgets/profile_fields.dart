import 'package:flutter/material.dart';

class ProfileFields extends StatelessWidget {
  const ProfileFields({
    super.key,
    required this.name,
    required this.bio,
    this.enabled = true,
  });

  final TextEditingController name;
  final TextEditingController bio;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextFormField(
        key: const Key('profile-name'),
        controller: name,
        enabled: enabled,
        maxLength: 32,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Name'),
        validator: (value) => value == null || value.trim().isEmpty
            ? 'Please enter a name.'
            : null,
      ),
      const SizedBox(height: 16),
      TextFormField(
        key: const Key('profile-bio'),
        controller: bio,
        enabled: enabled,
        maxLength: 100,
        maxLines: 3,
        decoration: const InputDecoration(labelText: 'About you (optional)'),
      ),
    ],
  );
}
