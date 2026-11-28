import 'package:sarthi_app/app/app_config.dart';
import 'bootstrap.dart';

void main() {
  // Entry point for ADMIN PRODUCTION
  bootstrap(env: 'prod', appType: AppType.admin);
}
