import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'landing_screen.dart';
import 'home_screen.dart';

// Root gate that restores the session on startup and chooses between
// the landing/login flow and the authenticated Home screen.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, this.auth});

  final AuthService? auth;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthService _auth;
  bool _initStarted = false;

  @override
  void initState() {
    super.initState();
    _auth = widget.auth ?? AuthService.instance;
    if (!_initStarted) {
      _initStarted = true;
      _auth.init();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _auth,
      builder: (context, _) {
        if (!_auth.isInitialized) {
          return const Scaffold(
            backgroundColor: Color(0xFFFFF8E1),
            body: Center(
              child: CircularProgressIndicator(color: Color(0xFFFF9800)),
            ),
          );
        }

        if (_auth.isAuthenticated) {
          return const HomeScreen();
        }

        return const LandingScreen();
      },
    );
  }
}
