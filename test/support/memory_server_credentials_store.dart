import 'package:portfolio_journal/services/server_credentials_store.dart';

class MemoryServerCredentialsStore implements ServerCredentialsStore {
  MemoryServerCredentialsStore([this.credentials]);

  ServerCredentials? credentials;
  int reads = 0;
  int saves = 0;

  @override
  Future<ServerCredentials?> read() async {
    reads++;
    return credentials;
  }

  @override
  Future<void> save(ServerCredentials credentials) async {
    saves++;
    this.credentials = credentials;
  }

  @override
  Future<void> clear() async {
    credentials = null;
  }
}
