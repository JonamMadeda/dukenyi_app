import 'package:http/browser_client.dart' as http;
import 'package:http/http.dart' as http_base;

http_base.Client createHttpClient({bool credentialed = false}) =>
    http.BrowserClient()..withCredentials = credentialed;
