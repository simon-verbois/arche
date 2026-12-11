import 'package:integration_test/integration_test.dart';

import '../test/documents_test.dart' as documents;
import '../test/search_index_test.dart' as search;
import '../test/session_concurrency_test.dart' as sessions;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // On Android the secure-storage fixture still uses the real engine transaction lock.
  sessions.main();
  search.main();
  documents.main();
}
