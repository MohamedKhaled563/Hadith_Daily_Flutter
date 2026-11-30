import 'package:integration_test/integration_test.dart';

import '../test/suites/notification_texts_suite.dart';

/// Device entry point — see the doc on [notificationTextsSuite].
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  notificationTextsSuite();
}
