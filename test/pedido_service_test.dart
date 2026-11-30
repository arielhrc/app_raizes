import 'package:flutter_test/flutter_test.dart';
import 'package:app_raizes/application/pedido_service.dart';
import 'package:app_raizes/domain/models.dart';
import 'package:app_raizes/domain/payment_gateway.dart';

void main() {
  late DateTime relogioAtual;
  late MockPaymentGateway gateway;
  late PedidoService service;

  setUp(() {
    relogioAtual = DateTime(2026, 11, 30, 12, 0, 0);
    gateway = MockPaymentGateway(
      atrasoNormal: Duration.zero,
      atrasoTimeout: const Duration(milliseconds: 90),
    );
    service = PedidoService(
      gateway: gateway,
      clock: () => relogioAtual,
      duracaoReserva: const Duration(minutes: 5),
      timeoutGateway: const Duration(milliseconds: 30),
    );
  });

  test('RF01 / RQ-05: bloqueia item de cozinha completa em unidade reduzida sem expor código HTTP', () {
    final unidadeReduzida = service.unidades[1];
    service.selecionarUnidade(unidadeReduzida);

    final cuscuz = service.cardapio.firstWhere((p) => p.id == 'P1');
    final erroUnidade = service.adicionarItem(cuscuz);

    expect(erroUnidade, isNotNull);
    expect(erroUnidade, isNot(contains('422')));
    expect(service.carrinho.containsKey('P1'), isFalse);
    expect(service.logs.first.evento, 'CARDAPIO_BLOQUEIO');
    expect(service.logs.first.statusCode, 422);
  });

  test('RQ-05: reserva separa estoque de verdade, bloqueia 2º carrinho e devolve na expiração natural com log', () {
    final bolo = service.cardapio.firstWhere((p) => p.id == 'P3');
    expect(bolo.estoque, 1);

    expect(service.adicionarItem(bolo), isNull);
    expect(service.iniciarReserva(), isNull);
    expect(bolo.estoque, 0);

    final segundoCliente = PedidoService(
      gateway: gateway,
      clock: () => relogioAtual,
      cardapioCompartilhado: service.cardapio,
    );
    expect(segundoCliente.adicionarItem(bolo), isNotNull);

    relogioAtual = relogioAtual.add(const Duration(minutes: 6));
    final expirou = service.verificarExpiracaoReserva();

    expect(expirou, isTrue);
    expect(service.statusPedido, StatusPedido.reservaExpirada);
    expect(bolo.estoque, 1);
    expect(
      service.logs.any(
        (l) => l.evento == 'RESERVA_EXPIRADA' && l.statusCode == 408,
      ),
      isTrue,
    );
  });

  test('RQ-05: pagamento aprovado com reserva ativa não faz baixa dupla no estoque', () async {
    final tapioca = service.cardapio.firstWhere((p) => p.id == 'P2');
    expect(tapioca.estoque, 12);

    service.adicionarItem(tapioca);
    service.iniciarReserva();
    expect(tapioca.estoque, 11);

    gateway.cenario = CenarioMockGateway.aprovado;
    final res = await service.processarPagamento();

    expect(res.sucesso, isTrue);
    expect(res.statusPedido, StatusPedido.recebido);
    expect(tapioca.estoque, 11);
  });

  test('RF03 (negativo): pagamento recusado (402) mantém reserva ativa e permite nova tentativa', () async {
    final tapioca = service.cardapio.firstWhere((p) => p.id == 'P2');
    service.adicionarItem(tapioca);
    service.iniciarReserva();
    gateway.cenario = CenarioMockGateway.recusado;

    final recusado = await service.processarPagamento();

    expect(recusado.sucesso, isFalse);
    expect(recusado.statusPedido, StatusPedido.aguardandoPagamento);
    expect(recusado.mensagemCliente, isNot(contains('402')));
    expect(service.reservaValida, isTrue);
    expect(tapioca.estoque, 11);
    expect(
      service.logs.any(
        (l) => l.evento == 'PAGAMENTO_RECUSADO' && l.statusCode == 402,
      ),
      isTrue,
    );

    gateway.cenario = CenarioMockGateway.aprovado;
    final novaTentativa = await service.processarPagamento();
    expect(novaTentativa.sucesso, isTrue);
    expect(novaTentativa.statusPedido, StatusPedido.recebido);
  });

  test(
    'RQ-01 e bloqueio pós-timeout: impede nova cobrança antes da reconciliação',
    () async {
      final tapioca = service.cardapio.firstWhere((p) => p.id == 'P2');
      service.adicionarItem(tapioca);
      service.iniciarReserva();
      gateway.cenario = CenarioMockGateway.timeout;

      final primeira = await service.processarPagamento();
      expect(primeira.sucesso, isFalse);
      expect(primeira.statusPedido, StatusPedido.aguardandoConfirmacao);
      expect(gateway.chamadasPagamento, 1);

      final bloqueada = await service.processarPagamento();
      expect(bloqueada.sucesso, isFalse);
      expect(bloqueada.statusPedido, StatusPedido.aguardandoConfirmacao);
      expect(gateway.chamadasPagamento, 1);
      expect(service.logs.first.evento, 'PAGAMENTO_BLOQUEADO_PENDENTE');
      expect(service.logs.first.statusCode, 409);
    },
  );

  test('RQ-02 (negativo): reconciliação após timeout comum retorna 404 e libera nova tentativa', () async {
    final tapioca = service.cardapio.firstWhere((p) => p.id == 'P2');
    service.adicionarItem(tapioca);
    service.iniciarReserva();
    final chaveOriginal = service.idempotencyKey;

    gateway.cenario = CenarioMockGateway.timeout;
    await service.processarPagamento();

    final rec = await service.reconciliarPagamentoPendente();
    expect(rec.sucesso, isFalse);
    expect(rec.statusPedido, StatusPedido.aguardandoPagamento);
    expect(service.idempotencyKey, isNot(equals(chaveOriginal)));
    expect(
      service.logs.any(
        (l) => l.evento == 'RECONCILIACAO_SEM_APROVACAO' && l.statusCode == 404,
      ),
      isTrue,
    );
  });

  test('RQ-02 (positivo): reconciliação após queda com aprovação efetiva pedido sem estorno', () async {
    final bolo = service.cardapio.firstWhere((p) => p.id == 'P3');
    service.adicionarItem(bolo);
    service.iniciarReserva();
    expect(bolo.estoque, 0);

    gateway.cenario = CenarioMockGateway.quedaComReconciliacao;
    final timeoutRes = await service.processarPagamento();
    expect(timeoutRes.statusPedido, StatusPedido.aguardandoConfirmacao);

    final rec = await service.reconciliarPagamentoPendente();
    expect(rec.sucesso, isTrue);
    expect(rec.statusPedido, StatusPedido.reconciliado);
    expect(bolo.estoque, 0);
    expect(gateway.chamadasEstorno, 0);
  });

  test('RQ-02 + RQ-05: reconciliação após expiração natural devolve estoque, registra log e estorna', () async {
    final bolo = service.cardapio.firstWhere((p) => p.id == 'P3');
    service.adicionarItem(bolo);
    service.iniciarReserva();
    expect(bolo.estoque, 0);

    gateway.cenario = CenarioMockGateway.quedaComReconciliacao;
    await service.processarPagamento();

    relogioAtual = relogioAtual.add(const Duration(minutes: 6));

    final rec = await service.reconciliarPagamentoPendente();
    expect(rec.sucesso, isTrue);
    expect(rec.statusPedido, StatusPedido.estornadoAutomatico);
    expect(bolo.estoque, 1);
    expect(gateway.chamadasEstorno, 1);
    expect(service.logs.any((l) => l.evento == 'RESERVA_EXPIRADA'), isTrue);
    expect(
      service.logs.any((l) => l.evento == 'ESTORNO_AUTOMATICO_RN02'),
      isTrue,
    );
  });

  test('RQ-08: 3 timeouts consecutivos (após reconciliação negativa) disparam alerta crítico', () async {
    final tapioca = service.cardapio.firstWhere((p) => p.id == 'P2');
    service.adicionarItem(tapioca);
    service.iniciarReserva();
    gateway.cenario = CenarioMockGateway.timeout;

    for (var i = 0; i < 3; i++) {
      await service.processarPagamento();
      await service.reconciliarPagamentoPendente();
    }

    expect(service.falhasConsecutivas, 3);
    expect(service.alertaCriticoDisparado, isTrue);
    expect(service.logs.any((l) => l.evento == 'ALERTA_CRITICO_RQ08'), isTrue);
  });

  test('Idempotência real: reenviar chave já concluída não aciona gateway nem altera estoque', () async {
    final tapioca = service.cardapio.firstWhere((p) => p.id == 'P2');
    service.adicionarItem(tapioca);
    service.iniciarReserva();
    gateway.cenario = CenarioMockGateway.aprovado;

    final primeira = await service.processarPagamento();
    final segunda = await service.processarPagamento();

    expect(primeira.sucesso, isTrue);
    expect(segunda.veioDeCacheIdempotencia, isTrue);
    expect(gateway.chamadasPagamento, 1);
    expect(tapioca.estoque, 11);
  });

  test('RQ-07 (LGPD - negativo e opt-in): bloqueia opt-in sem e-mail válido e não grava e-mail nos logs', () {
    expect(
      service.validarConsentimentoLgpd(aceitouFidelidade: true, email: ''),
      isNotNull,
    );
    expect(
      service.validarConsentimentoLgpd(
        aceitouFidelidade: true,
        email: 'cliente@exemplo.com',
      ),
      isNull,
    );

    final todosLogs = service.logs.map((l) => l.toJson()).join('\n');
    expect(todosLogs, isNot(contains('cliente@exemplo.com')));
    expect(todosLogs, contains('v1.0'));
  });

  test('RQ-07 (LGPD - positivo / pedido avulso): registra PEDIDO_AVULSO_MINIMIZADO sem coletar dados pessoais', () {
    final erro = service.validarConsentimentoLgpd(
      aceitouFidelidade: false,
      email: '',
    );

    expect(erro, isNull);
    expect(service.logs.first.evento, 'PEDIDO_AVULSO_MINIMIZADO');
    expect(service.logs.first.statusCode, 200);
  });

  test('RQ-04 (Modo Degradado): bloqueia checkout no App offline e gera senha local no Totem', () async {
    final tapioca = service.cardapio.firstWhere((p) => p.id == 'P2');
    service.adicionarItem(tapioca);
    service.iniciarReserva();
    service.alternarModoOffline(true);

    service.canalAtual = CanalAtendimento.app;
    final resApp = await service.processarPagamento();
    expect(resApp.sucesso, isFalse);

    service.canalAtual = CanalAtendimento.totem;
    final resTotem = service.confirmarNoTotemOffline();
    expect(resTotem.sucesso, isTrue);
    expect(service.senhaLocal, startsWith('LOC-'));
  });
}
