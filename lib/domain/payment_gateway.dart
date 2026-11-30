import 'dart:async';
import 'dart:math';

import 'models.dart';

abstract class PaymentGateway {
  Future<RespostaGateway> solicitarPagamento({
    required double valor,
    required String idempotencyKey,
  });

  Future<RespostaGateway> consultarStatusTransacao({
    required String idempotencyKey,
  });

  Future<bool> solicitarEstorno({required String transactionId});
}

class MockPaymentGateway implements PaymentGateway {
  CenarioMockGateway cenario;
  Duration atrasoNormal;
  Duration atrasoTimeout;
  int chamadasPagamento = 0;
  int chamadasEstorno = 0;

  final Map<String, RespostaGateway> _aprovacoesExternas = {};

  MockPaymentGateway({
    this.cenario = CenarioMockGateway.aprovado,
    this.atrasoNormal = const Duration(milliseconds: 400),
    this.atrasoTimeout = const Duration(seconds: 16),
  });

  @override
  Future<RespostaGateway> solicitarPagamento({
    required double valor,
    required String idempotencyKey,
  }) async {
    chamadasPagamento++;

    switch (cenario) {
      case CenarioMockGateway.aprovado:
        await Future.delayed(atrasoNormal);
        final resp = RespostaGateway(
          aprovado: true,
          statusCode: 200,
          transactionId: 'TXN-${Random().nextInt(899999) + 100000}',
          motivo: 'Pagamento aprovado',
        );
        _aprovacoesExternas[idempotencyKey] = resp;
        return resp;

      case CenarioMockGateway.recusado:
        await Future.delayed(atrasoNormal);
        return const RespostaGateway(
          aprovado: false,
          statusCode: 402,
          motivo: 'Transação não autorizada pelo emissor',
        );

      case CenarioMockGateway.timeout:
        await Future.delayed(atrasoTimeout);
        return const RespostaGateway(
          aprovado: false,
          statusCode: 504,
          motivo: 'Gateway não concluiu a transação no tempo limite',
        );

      case CenarioMockGateway.quedaComReconciliacao:
        _aprovacoesExternas[idempotencyKey] = RespostaGateway(
          aprovado: true,
          statusCode: 200,
          transactionId: 'TXN-REC-${Random().nextInt(89999) + 10000}',
          motivo: 'Transação aprovada externamente antes da queda de retorno',
        );
        await Future.delayed(atrasoTimeout);
        return const RespostaGateway(
          aprovado: false,
          statusCode: 504,
          motivo: 'Conexão perdida após aprovação externa',
        );
    }
  }

  @override
  Future<RespostaGateway> consultarStatusTransacao({
    required String idempotencyKey,
  }) async {
    await Future.delayed(atrasoNormal);
    final encontrada = _aprovacoesExternas[idempotencyKey];
    if (encontrada != null) {
      return encontrada;
    }
    return const RespostaGateway(
      aprovado: false,
      statusCode: 404,
      motivo: 'Nenhuma transação aprovada encontrada para esta chave',
    );
  }

  @override
  Future<bool> solicitarEstorno({required String transactionId}) async {
    chamadasEstorno++;
    await Future.delayed(const Duration(milliseconds: 150));
    return true;
  }
}
