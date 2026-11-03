import '../app/app_configuration.dart';
import '../services/market_data_service.dart';
import '../services/portfolio_server_client.dart';
import 'investment_repository.dart';
import 'local_json_investment_repository.dart';
import 'server_backed_investment_repository.dart';

class InvestmentRepositoryFactory {
  const InvestmentRepositoryFactory._();

  static Future<InvestmentRepository> open(
    AppConfiguration configuration,
  ) async {
    if (configuration.dataMode == PortfolioDataMode.local) {
      return LocalJsonInvestmentRepository.open();
    }
    final client = HttpPortfolioServerClient(
      baseUrl: configuration.serverUrl!,
      bearerToken: configuration.serverToken!,
    );
    final market = CompositeMarketDataService(
      securitiesAndFx: ServerMarketDataService(client),
    );
    try {
      return await ServerBackedInvestmentRepository.open(
        client: client,
        marketDataService: market,
      );
    } catch (_) {
      market.close();
      client.close();
      rethrow;
    }
  }
}
