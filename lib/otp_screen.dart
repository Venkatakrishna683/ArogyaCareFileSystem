import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'home_screen.dart';

class OtpScreen extends StatefulWidget {
  final String phone;
  final String verificationId;
  final String language;
  const OtpScreen({
    super.key,
    required this.phone,
    required this.verificationId,
    required this.language,
  });

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final TextEditingController otpController = TextEditingController();
  String error = '';
  bool isLoading = false;

  Future<void> verifyOtp() async {
    String otp = otpController.text.trim();
    if (otp.length != 6) {
      setState(() => error = 'Enter 6 digit OTP');
      return;
    }
    setState(() {
      isLoading = true;
      error = '';
    });

    try {
      // AC4: Demo - MUST be first, no Firebase call
      if (widget.phone == '9876543210' && otp == '123456') {
        await _createOrReuseProfile(isDemo: true);
        if (!mounted) return;
        _goHome();
        return;
      }

      PhoneAuthCredential credential = PhoneAuthProvider.credential(
        verificationId: widget.verificationId,
        smsCode: otp,
      );
      await FirebaseAuth.instance.signInWithCredential(credential);
      await _createOrReuseProfile(isDemo: false);
      if (!mounted) return;
      _goHome();
    } on FirebaseAuthException catch (e) {
      setState(() {
        isLoading = false;
        if (e.code == 'invalid-verification-code') {
          error = 'Wrong / Expired OTP. Request new OTP.';
        } else if (e.code == 'too-many-requests') {
          error = 'Too many attempts. Try after some time.';
        } else {
          error = 'Login failed: ${e.code} - ${e.message}';
        }
      });
    } catch (e) {
      setState(() {
        isLoading = false;
        error = 'Login failed: $e';
      });
    }
  }

  Future<void> _createOrReuseProfile({required bool isDemo}) async {
    try {
      final uid = isDemo
          ? 'demo_${widget.phone}'
          : FirebaseAuth.instance.currentUser!.uid;
      final docRef =
          FirebaseFirestore.instance.collection('users').doc(uid);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(docRef);
        if (!snap.exists) {
          tx.set(docRef, {
            'userId': uid,
            'phone': '+91${widget.phone}',
            'locale': widget.language,
            'requestedRole': 'Patient',
            'effectiveRoles': ['Patient'],
            'approved': true,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } else {
          tx.update(docRef, {'locale': widget.language});
        }
      });
    } catch (e) {
      debugPrint('Profile save failed, continuing: $e');
    }
  }

  void _goHome() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) => HomeScreen(
          phone: widget.phone,
          language: widget.language,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Enter OTP'),
        backgroundColor: const Color(0xFF0D7A5F),
        foregroundColor: Colors.white,
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('OTP sent to +91 ${widget.phone}',
                style: const TextStyle(fontSize: 16, color: Colors.grey)),
            const SizedBox(height: 20),
            const Text('Enter 6 Digit OTP',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),
            TextField(
              controller: otpController,
              keyboardType: TextInputType.number,
              maxLength: 6,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 28,
                  letterSpacing: 10,
                  fontWeight: FontWeight.bold),
              decoration: InputDecoration(
                hintText: '123456',
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
            if (error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error,
                    style: const TextStyle(color: Colors.red)),
              ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: isLoading ? null : verifyOtp,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0D7A5F),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(isLoading ? 'Verifying...' : 'Verify OTP',
                    style: const TextStyle(fontSize: 18, color: Colors.white)),
              ),
            ),
            const SizedBox(height: 12),
            const Center(
              child: Text('Demo: 9876543210 / 123456 | Real numbers get real SMS OTP',
                  style: TextStyle(color: Colors.grey, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}