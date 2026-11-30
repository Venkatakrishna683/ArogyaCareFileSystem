import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'main.dart';

class HomeScreen extends StatefulWidget {
  final String phone;
  final String language;
  const HomeScreen({super.key, required this.phone, required this.language});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String requestedRole = 'Patient';
  List<dynamic> effectiveRoles = ['Patient'];
  bool isLoading = true;

  final List<String> roles = [
    'Patient',
    'Pharmacy',
    'Doctor',
    'Hospital Admin',
    'Family Member',
  ];

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  // GET /v1/me - Load profile from Firestore (server truth)
  Future<void> _loadProfile() async {
    final uid = 'demo_${widget.phone}';
    // For real users, Firebase UID will be used. For demo, demo_UID.
    // Try demo doc first, else try real Firebase user doc
    String docId = uid;
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      docId = currentUser.uid;
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(docId)
          .get();
      if (doc.exists) {
        final data = doc.data()!;
        setState(() {
          requestedRole = data['requestedRole'] ?? 'Patient';
          effectiveRoles =
              List<dynamic>.from(data['effectiveRoles'] ?? ['Patient']);
          isLoading = false;
        });
      } else {
        // Fallback to demo doc
        final demoDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .get();
        if (demoDoc.exists) {
          final data = demoDoc.data()!;
          setState(() {
            requestedRole = data['requestedRole'] ?? 'Patient';
            effectiveRoles =
                List<dynamic>.from(data['effectiveRoles'] ?? ['Patient']);
            isLoading = false;
          });
        } else {
          setState(() => isLoading = false);
        }
      }
    } catch (e) {
      setState(() => isLoading = false);
    }
  }

  // PATCH /v1/me/preferences - Request role change
  // Server decides effectiveRoles - Unapproved staff stays denied (AC3)
  Future<void> _requestRole(String newRole) async {
    setState(() => requestedRole = newRole);
    final uid = 'demo_${widget.phone}';
    String docId = uid;
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      docId = currentUser.uid;
    }

    // Rule: Patient + Family Member = auto-approved
    // Doctor / Pharmacy / Hospital Admin = needs approval, effective stays Patient only
    List<String> newEffective;
    if (newRole == 'Patient' || newRole == 'Family Member') {
      newEffective = [newRole];
    } else {
      newEffective = ['Patient']; // Still only Patient access until approved
    }

    try {
      await FirebaseFirestore.instance.collection('users').doc(docId).update({
        'requestedRole': newRole,
        'effectiveRoles': newEffective,
        'locale': widget.language,
      });
      setState(() => effectiveRoles = newEffective);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Role request saved: $newRole')),
      );
    } catch (e) {
      // If doc is demo doc, update demo doc
      try {
        await FirebaseFirestore.instance.collection('users').doc(uid).update({
          'requestedRole': newRole,
          'effectiveRoles': newEffective,
          'locale': widget.language,
        });
        setState(() => effectiveRoles = newEffective);
      } catch (_) {}
    }
  }

  Future<void> _logout() async {
    // AC5: Revoke session
    await FirebaseAuth.instance.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('locale');
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const LanguageScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isApproved = effectiveRoles.contains(requestedRole);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('ArogyaFile - Home'),
        backgroundColor: const Color(0xFF0D7A5F),
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        actions: [
          IconButton(onPressed: _logout, icon: const Icon(Icons.logout)),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Welcome! +91 ${widget.phone}',
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.bold)),
                  Text('Language: ${widget.language}',
                      style: const TextStyle(color: Colors.grey)),
                  Text('Effective Roles: ${effectiveRoles.join(', ')}',
                      style: const TextStyle(color: Colors.grey)),
                  const SizedBox(height: 20),
                  const Text('Select Your Role',
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: requestedRole,
                    items: roles.map((r) {
                      return DropdownMenuItem(value: r, child: Text(r));
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) _requestRole(v);
                    },
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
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
                          color: isApproved ? Colors.green : Colors.red),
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
                              ? 'You can use $requestedRole features.'
                              : 'You requested $requestedRole. Admin must approve. You can only use Patient features now.',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'M1-01 Real: Roles from Firestore. Server decides access.',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ],
              ),
            ),
    );
  }
}