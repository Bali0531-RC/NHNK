import 'package:http/http.dart' as http;

/// Web (and any platform without dart:io): the browser does TLS, nothing to add.
http.Client createElteHttpClient() => http.Client();
