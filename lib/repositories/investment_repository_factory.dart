import '../app/app_configuration.dart';
import '../services/market_data_service.dart';
import '../services/portfolio_server_client.dart';
import 'investment_repository.dart';
import 'local_json_investment_repository.dart';
import 'server_backed_investment_repository.dart';

class InvestmentRepositoryFactory {
  const InvestmentRepositoryFactory._();

  static Future<InvestmentRepository> open(AppConfiguration configuration) {
    if (configuration.dataMode == PortfolioDataMode.local) {
      return LocalJsonInvestmentRepository.open();
    }
    final client = HttpPortfolioServerClient(
      baseUrl: configuration.serverUrl!,
      bearerToken: configuration.serverToken!,
    );
    return ServerBackedInvestmentRepository.open(
      client: client,
      marketDataService: CompositeMarketDataService(
        securitiesAndFx: ServerMarketDataService(client),
      ),
    );
  }
}
