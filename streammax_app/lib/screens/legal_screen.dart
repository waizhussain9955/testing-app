import 'package:flutter/material.dart';

/// Privacy Policy / Terms & Conditions, shown from My Profile.
class LegalScreen extends StatelessWidget {
  final String title;
  final String body;
  const LegalScreen({super.key, required this.title, required this.body});

  static const String privacyPolicy = '''
Last updated: 19 December 2026

StreamMax ("the app") respects your privacy. This policy explains what data the app uses.

1. Data stored on your device
Your watch history, downloads, profile name/avatar, and settings are stored only on your device. We do not have access to them and they are not sent to our servers.

2. Advertising (Google AdMob)
The app shows ads provided by Google AdMob. Google may collect device identifiers, IP address, and ad interaction data to serve and measure ads, as described in Google's Privacy Policy (policies.google.com/privacy). You can limit ad personalization in your device settings.

3. Firebase
The app uses Firebase (Google) for push notifications and basic analytics/crash information. Firebase may collect device and app usage data as described in Google's Privacy Policy.

4. Third-party content
Movies and shows are streamed from third-party sources. Those sources may collect data under their own privacy policies when you play content. We do not control those services.

5. Children
The app is not directed at children under 13.

6. Changes
We may update this policy. Continued use of the app means you accept the updated policy.

7. Contact
For privacy questions, contact the developer through the app's store listing.
''';

  static const String terms = '''
Last updated: 19 December 2026

By using StreamMax ("the app") you agree to these terms.

1. The app is a media player and browser. It does not host, upload, or store any movies or shows on its own servers. Content is provided by third-party sources.

2. You are responsible for how you use the app and for complying with the laws of your country, including copyright law. If you believe content infringes your rights, contact the third-party source hosting it.

3. Downloads are for your personal, offline viewing only. Do not redistribute downloaded content.

4. The app is provided "as is" without warranties. Streams may be unavailable, slow, or removed by their sources at any time.

5. Ads are shown to support the app. Ad content is provided by Google AdMob and is the responsibility of the advertisers.

6. We may update the app and these terms at any time. Continued use means you accept the changes.

7. To the maximum extent permitted by law, the developer is not liable for damages arising from use of the app or third-party content.
''';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0C10),
      appBar: AppBar(
        title: Text(title,
            style: const TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF0A0C10),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Text(
          body,
          style: const TextStyle(
              color: Color(0xFFC7CCD6), fontSize: 13.5, height: 1.55),
        ),
      ),
    );
  }
}
