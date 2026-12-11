import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:delivery/components/app_button.dart';
import 'package:delivery/components/input_textfield.dart';
import 'package:delivery/pages/home.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/auth_service.dart';
import 'package:delivery/services/location_service.dart';

class Login extends StatefulWidget {
  const Login({super.key});

  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final userdetailsController = TextEditingController();
  final passController = TextEditingController();
  bool _obscurePassword = true;

  Future<void> userSignIn(BuildContext context) async {
    final String user = userdetailsController.text.trim();
    final String password = passController.text.trim();

    // Show loading dialog
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Text("Logging in..."),
          ],
        ),
      ),
    );

    String? error;
    try {
      // Sent once: login is never retried automatically.
      await AuthService.login(user, password);
    } on ApiException catch (e) {
      error = e.message;
    } on TimeoutException {
      error = 'The server took too long to respond. Try again.';
    } on SocketException {
      error = 'Network error. Could not reach the server.';
    } catch (e) {
      error = 'Network error. Could not reach the server.';
    }

    if (!context.mounted) return;
    Navigator.of(context).pop(); // close loader

    if (error != null) {
      _showErrorDialog(context, error);
      return;
    }

    await LocationService.requestPermissionIfNeeded();
    if (!context.mounted) return;

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const HomePage()),
    );
  }

  void _showErrorDialog(BuildContext context, String message) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Login Failed"),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[300],
      body: SafeArea(
        child: SingleChildScrollView(
          child: Center(
            child: Column(
              children: [
                const SizedBox(height: 50),
                const Icon(Icons.lock, size: 100),
                const SizedBox(height: 60),
                Text(
                  'Welcome to LEDGERCTRL',
                  style: TextStyle(color: Colors.grey[800], fontSize: 16),
                ),
                const SizedBox(height: 10),
                InputTextfield(
                  controller: userdetailsController,
                  hintText: 'Email',
                  obscureText: false,
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 25.0),
                  child: TextField(
                    controller: passController,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      hintText: 'Password',
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscurePassword = !_obscurePassword;
                          });
                        },
                      ),
                      border: const OutlineInputBorder(),
                      filled: true,
                      fillColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                AppButton(
                  onTap: () => userSignIn(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
