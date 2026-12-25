import 'package:connectivity_plus/connectivity_plus.dart';

/// Online version of the privacy policy.
const String kPrivacyPolicyUrl =
    'https://sites.google.com/view/privacy-policy-warrantymanager/home';

/// Checks whether the device has a network connection.
///
/// Only the connection status (Wi-Fi, mobile data, Ethernet, …) is
/// read via ACCESS_NETWORK_STATE – no data is transmitted and no
/// reachability probe is made.
Future<bool> isOnline() async {
  try {
    final results = await Connectivity().checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  } catch (_) {
    return false;
  }
}
