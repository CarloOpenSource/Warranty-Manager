import 'package:connectivity_plus/connectivity_plus.dart';

/// Online-Fassung der Datenschutzerklärung.
const String kPrivacyPolicyUrl =
    'https://sites.google.com/view/privacy-policy-warrantymanager/home';

/// Prüft, ob das Gerät eine Netzwerkverbindung hat.
///
/// Die App besitzt keine INTERNET-Berechtigung, daher ist eine echte
/// Erreichbarkeitsprüfung (DNS/HTTP) nicht möglich. Es wird nur der
/// Verbindungsstatus (WLAN, Mobilfunk, Ethernet …) über
/// ACCESS_NETWORK_STATE gelesen – dabei werden keine Daten übertragen.
Future<bool> isOnline() async {
  try {
    final results = await Connectivity().checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  } catch (_) {
    return false;
  }
}
