import 'package:flutter/material.dart';
import 'package:delivery/pages/splash.dart';
import 'package:delivery/pages/home.dart';
import 'package:delivery/pages/login.dart';
import 'package:delivery/services/api_client.dart';
import 'package:delivery/services/tracking_service.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // When the session can't be renewed, go back to the login screen.
  ApiClient.onSessionExpired = () {
    TrackingService.instance.reset();
    navigatorKey.currentState?.pushNamedAndRemoveUntil('/login', (route) => false);
  };
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Delivery App',
      theme: ThemeData(
        primarySwatch: Colors.blue,
      ),
      initialRoute: '/',
      routes: {
        '/': (context) => const SplashScreen(),
        '/home': (context) => const HomePage(),
        '/login': (context) => const Login(),
      },
    );
  }
}
