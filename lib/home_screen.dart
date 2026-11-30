import 'package:flutter/material.dart';
import 'main.dart';

class HomeScreen extends StatefulWidget {
  final String phone;
  final String language;
  const HomeScreen({super.key, required this.phone, required this.language});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String selectedRole = 'Patient';
  bool isApproved = true; // For demo: Patient is approved, Staff needs approval

  final List<String> roles = [
    'Patient',
    'Pharmacy',
    'Doctor',
    'Hospital Admin',
    'Family Member',
  ];

  void onRoleChanged(String? newRole) {
    if (newRole == null) return;
    setState(() {
      selectedRole = newRole;
      // Rule from M1-01: Unapproved staff cannot access privileged features
      // For demo: Only Patient + Family Member are auto-approved
      // Doctor / Pharmacy / Hospital Admin need approval
      if (newRole == 'Patient' || newRole == 'Family Member') {
        isApproved = true;
      } else {
        isApproved = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('ArogyaFile - Home'),
        backgroundColor: const Color(0xFF0D7A5F),
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            onPressed: () {
              // Logout - Go back to Language Screen, clear session
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(
                  builder: (context) => const LanguageScreen(),
                ),
                (route) => false,
              );
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Logged out. Session cleared.')),
              );
            },
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Welcome! +91 ${widget.phone}',
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.bold)),
            Text('Language: ${widget.language}',
                style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 20),
            const Text('Select Your Role',
                style:
                    TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: selectedRole,
              items: roles.map((r) {
                return DropdownMenuItem(value: r, child: Text(r));
              }).toList(),
              onChanged: onRoleChanged,
              decoration: InputDecoration(
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isApproved
                    ? Colors.green.shade50
                    : Colors.red.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isApproved ? Colors.green : Colors.red,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isApproved
                        ? '✅ Access Allowed'
                        : '⛔ Access Denied - Waiting for Approval',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isApproved ? Colors.green : Colors.red,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isApproved
                        ? 'You can use $selectedRole features.'
                        : 'You requested $selectedRole role. Admin must approve. You cannot use privileged features now.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'M1-01 Demo: Patient = Allowed, Doctor/Pharmacy/Hospital Admin = Needs Approval',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}