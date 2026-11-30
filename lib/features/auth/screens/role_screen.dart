import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';

class RoleScreen extends StatelessWidget {
  const RoleScreen({super.key});
  @override Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();
    final roles = [
      ('patient', 'Patient', 'My own prescriptions'),
      ('family_member', 'Family Member', 'Manage family vault'),
      ('doctor', 'Doctor', 'Needs approval'),
      ('pharmacy', 'Pharmacy', 'Needs approval'),
      ('hospital_admin', 'Hospital Admin', 'Needs approval'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Choose your role')),
      body: ListView(children: [
        for (final r in roles)
          ListTile(
            title: Text(r.$2), subtitle: Text(r.$3),
            trailing: p.profile?.requestedRole == r.$1 ? const Icon(Icons.check, color: Colors.teal) : null,
            onTap: () async {
              await p.requestRole(r.$1);
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(r.$1 == 'patient' || r.$1 == 'family_member'
                    ? 'Role saved'
                    : 'Request sent - Approval pending. Privileged access denied until approved.'), // AC3
              ));
            },
          ),
        if (p.profile != null && !p.profile!.isApproved)
          const Padding(padding: EdgeInsets.all(16),
            child: Text('Staff approval pending - You can use Patient features only.', style: TextStyle(color: Colors.orange))),
      ]),
    );
  }
}