import 'dart:async';
import 'dart:math';

import '../domain/models.dart';
import '../domain/payment_gateway.dart';

class PedidoService {
  static const String versaoTermoLgpd = 'v1.0';

  final PaymentGateway gateway;
  final DateTime Function() clock;
  Duration duracaoReserva;
  Duration timeoutGateway;

  final List<Unidade> unidades = const [
    Unidade(
      id: 'REC-01',
      nome: 'Recife Matriz - Derby',
      descricao: 'Cozinha Completa',
      cozinhaCompleta: true,
    ),
    Unidade(
      id: 'JF-02',
      nome: 'Shopping Express',
      descricao: 'Formato Reduzido (sem chapa/cozinha)',
      cozinhaCompleta: false,
    ),
  ];

  late Unidade unidadeAtual;
  late List<Produto> cardapio;
  final Map<String, int> carrinho = {};
  final Map<String, int> _itensReservados = {};

  CanalAtendimento canalAtual = CanalAtendimento.app;
  bool modoOffline = false;

  DateTime? reservaExpiraEm;
  bool _reservaAtivaFlag = false;

  int falhasConsecutivas = 0;
  bool alertaCriticoDisparado = false;

  String correlationId = '';
  String idempotencyKey = '';
  String? ultimoTransactionId;
  String senhaLocal = '';
  StatusPedido statusPedido = StatusPedido.aberto;

  final Map<String, ResultadoOperacao> _chavesProcessadas = {};
  final List<LogEvento> logs = [];

  PedidoService({
    required this.gateway,
    DateTime Function()? clock,
    List<Produto>? cardapioCompartilhado,
    this.duracaoReserva = const Duration(minutes: 5),
    this.timeoutGateway = const Duration(seconds: 15),
  }) : clock = clock ?? DateTime.now {
    unidadeAtual = unidades.first;
    if (cardapioCompartilhado != null) {
      cardapio = cardapioCompartilhado;
    } else {
      resetarCardapio();
    }
    gerarNovasChaves();
  }

  void resetarCardapio() {
    _itensReservados.clear();
    cardapio = [
      Produto(
        id: 'P1',
        nome: 'Cuscuz Recheado Carne de Sol',
        preco: 22.90,
        estoque: 8,
        requerCozinhaCompleta: true,
      ),
      Produto(
        id: 'P2',
        nome: 'Tapioca Manteiga de Garrafa',
        preco: 14.50,
        estoque: 12,
      ),
      Produto(id: 'P3', nome: 'Bolo de Macaxeira', preco: 11.00, estoque: 1),
      Produto(
        id: 'P4',
        nome: 'Canjica Tradicional',
        preco: 13.50,
        estoque: 5,
        sazonalJunino: true,
      ),
    ];
    carrinho.clear();
    _reservaAtivaFlag = false;
    reservaExpiraEm = null;
    statusPedido = StatusPedido.aberto;
  }

  void selecionarUnidade(Unidade unidade) {
    _devolverItensReservados();
    unidadeAtual = unidade;
    carrinho.clear();
    _reservaAtivaFlag = false;
    reservaExpiraEm = null;
    statusPedido = StatusPedido.aberto;
  }

  void iniciarNovoPedido() {
    _devolverItensReservados();
    carrinho.clear();
    _reservaAtivaFlag = false;
    reservaExpiraEm = null;
    ultimoTransactionId = null;
    statusPedido = StatusPedido.aberto;
    gerarNovasChaves();
  }

  void gerarNovasChaves() {
    final r = Random().nextInt(899999) + 100000;
    correlationId = 'corr-$r';
    idempotencyKey = 'idem-${clock().millisecondsSinceEpoch}-$r';
  }

  void registrarLog(String evento, int statusCode, String detalhe) {
    logs.insert(
      0,
      LogEvento(
        timestamp: clock().toIso8601String(),
        correlationId: correlationId,
        unidadeId: unidadeAtual.id,
        canal: canalAtual == CanalAtendimento.totem ? 'TOTEM' : 'APP',
        evento: evento,
        statusCode: statusCode,
        detalhe: detalhe,
      ),
    );
  }

  double get totalCarrinho {
    double soma = 0;
    carrinho.forEach((id, qtd) {
      final p = cardapio.firstWhere((item) => item.id == id);
      soma += p.preco * qtd;
    });
    return soma;
  }

  int get quantidadeItens => carrinho.values.fold(0, (a, b) => a + b);

  bool get reservaValida {
    if (!_reservaAtivaFlag || reservaExpiraEm == null) return false;
    return !clock().isAfter(reservaExpiraEm!);
  }

  int get segundosRestantesReserva {
    if (!reservaValida || reservaExpiraEm == null) return 0;
    final diff = reservaExpiraEm!.difference(clock()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  void _devolverItensReservados() {
    _itensReservados.forEach((id, qtd) {
      final prod = cardapio.firstWhere((p) => p.id == id);
      prod.estoque += qtd;
    });
    _itensReservados.clear();
  }

  bool verificarExpiracaoReserva() {
    if (_reservaAtivaFlag &&
        reservaExpiraEm != null &&
        clock().isAfter(reservaExpiraEm!)) {
      _reservaAtivaFlag = false;
      _devolverItensReservados();
      if (statusPedido == StatusPedido.aguardandoPagamento ||
          statusPedido == StatusPedido.aberto) {
        statusPedido = StatusPedido.reservaExpirada;
      }
      registrarLog(
        'RESERVA_EXPIRADA',
        408,
        'Prazo de reserva expirou naturalmente; itens devolvidos ao estoque local',
      );
      return true;
    }
    return false;
  }

  String? adicionarItem(Produto produto) {
    verificarExpiracaoReserva();

    if (produto.requerCozinhaCompleta && !unidadeAtual.cozinhaCompleta) {
      registrarLog(
        'CARDAPIO_BLOQUEIO',
        422,
        'Item ${produto.id} indisponível na unidade reduzida ${unidadeAtual.id}',
      );
      return '${produto.nome} não está disponível nesta unidade.';
    }

    final qtdAtual = carrinho[produto.id] ?? 0;
    final disponivelParaEsteCarrinho =
        produto.estoque + (_itensReservados[produto.id] ?? 0);

    if (qtdAtual + 1 > disponivelParaEsteCarrinho) {
      registrarLog(
        'ESTOQUE_INSUFICIENTE',
        422,
        'Tentativa de adicionar ${produto.id} além do estoque ($disponivelParaEsteCarrinho)',
      );
      return 'Estoque insuficiente para ${produto.nome}.';
    }

    carrinho[produto.id] = qtdAtual + 1;
    return null;
  }

  String? iniciarReserva() {
    verificarExpiracaoReserva();
    _devolverItensReservados();

    for (final entry in carrinho.entries) {
      final prod = cardapio.firstWhere((p) => p.id == entry.key);
      if (entry.value > prod.estoque) {
        registrarLog(
          'RESERVA_NEGADA_ESTOQUE',
          422,
          'Estoque insuficiente ao tentar reservar ${prod.id} (solicitado: ${entry.value}, disponível: ${prod.estoque})',
        );
        return 'Não há estoque suficiente para reservar ${prod.nome}.';
      }
    }

    carrinho.forEach((id, qtd) {
      final prod = cardapio.firstWhere((p) => p.id == id);
      prod.estoque -= qtd;
      _itensReservados[id] = qtd;
    });

    _reservaAtivaFlag = true;
    reservaExpiraEm = clock().add(duracaoReserva);
    statusPedido = StatusPedido.aguardandoPagamento;
    gerarNovasChaves();
    registrarLog(
      'RESERVA_ESTOQUE',
      200,
      'Itens separados no estoque local por ${duracaoReserva.inMinutes} min ($idempotencyKey)',
    );
    return null;
  }

  void forcarExpiracaoReserva() {
    if (_itensReservados.isEmpty && !_reservaAtivaFlag) return;
    _reservaAtivaFlag = false;
    reservaExpiraEm = clock().subtract(const Duration(seconds: 1));
    _devolverItensReservados();
    if (statusPedido != StatusPedido.aguardandoConfirmacao) {
      statusPedido = StatusPedido.reservaExpirada;
    }
    registrarLog(
      'RESERVA_EXPIRADA',
      408,
      'Reserva expirada manualmente (simulação); itens devolvidos ao estoque local',
    );
  }

  void alternarModoOffline(bool offline) {
    modoOffline = offline;
    registrarLog(
      offline ? 'MODO_DEGRADADO_ON' : 'MODO_DEGRADADO_OFF',
      offline ? 503 : 200,
      offline
          ? 'Queda de link detectada; modo degradado ativo'
          : 'Conexão restabelecida; fila local pronta para sincronização',
    );
  }

  String? validarConsentimentoLgpd({
    required bool aceitouFidelidade,
    required String email,
  }) {
    if (!aceitouFidelidade) {
      registrarLog(
        'PEDIDO_AVULSO_MINIMIZADO',
        200,
        'Pedido avulso sem opt-in; nenhum dado pessoal coletado para perfilamento',
      );
      return null;
    }

    final limpo = email.trim();
    if (limpo.isEmpty || !limpo.contains('@') || !limpo.contains('.')) {
      registrarLog(
        'LGPD_VALIDACAO_EMAIL',
        400,
        'Opt-in bloqueado por ausência de e-mail válido',
      );
      return 'Informe um e-mail válido para participar do programa de fidelidade.';
    }

    registrarLog(
      'LGPD_OPT_IN_REGISTRADO',
      200,
      'Consentimento registrado (termo $versaoTermoLgpd; sem exposição de dados pessoais no log)',
    );
    return null;
  }

  ResultadoOperacao confirmarNoTotemOffline() {
    verificarExpiracaoReserva();
    _itensReservados.clear();
    _reservaAtivaFlag = false;
    senhaLocal = 'LOC-${Random().nextInt(899) + 100}';
    statusPedido = StatusPedido.aguardandoCaixa;
    registrarLog(
      'SENHA_CAIXA_OFFLINE',
      200,
      'Modo degradado (Totem): senha $senhaLocal emitida para pagamento no caixa',
    );
    return ResultadoOperacao(
      sucesso: true,
      mensagemCliente:
          'Apresente a senha $senhaLocal no caixa para finalizar o pagamento.',
      statusPedido: statusPedido,
    );
  }

  Future<ResultadoOperacao> processarPagamento() async {
    verificarExpiracaoReserva();

    if (modoOffline && canalAtual == CanalAtendimento.app) {
      registrarLog(
        'APP_OFFLINE_BLOQUEADO',
        503,
        'Tentativa de checkout no App sem conexão com a nuvem',
      );
      return const ResultadoOperacao(
        sucesso: false,
        mensagemCliente: 'Você está sem conexão. O aplicativo precisa de internet para concluir pedidos online.',
        statusPedido: StatusPedido.aguardandoPagamento,
      );
    }

    if (statusPedido == StatusPedido.aguardandoConfirmacao) {
      registrarLog(
        'PAGAMENTO_BLOQUEADO_PENDENTE',
        409,
        'Nova cobrança bloqueada enquanto $idempotencyKey aguarda reconciliação',
      );
      return const ResultadoOperacao(
        sucesso: false,
        mensagemCliente: 'Já existe um pagamento em análise para este pedido. Verifique o status antes de tentar novamente.',
        statusPedido: StatusPedido.aguardandoConfirmacao,
      );
    }

    if (_chavesProcessadas.containsKey(idempotencyKey)) {
      final anterior = _chavesProcessadas[idempotencyKey]!;
      registrarLog(
        'IDEMPOTENCIA_REUTILIZADA',
        200,
        'Chave $idempotencyKey já processada; evitando cobrança duplicada',
      );
      return ResultadoOperacao(
        sucesso: anterior.sucesso,
        mensagemCliente: 'Esta transação já foi processada anteriormente (proteção contra duplicidade).',
        statusPedido: anterior.statusPedido,
        transactionId: anterior.transactionId,
        veioDeCacheIdempotencia: true,
      );
    }

    registrarLog(
      'PAGAMENTO_INICIADO',
      102,
      'Solicitando pagamento ao gateway (timeout configurado: ${timeoutGateway.inSeconds}s)',
    );

    try {
      final resp = await gateway
          .solicitarPagamento(
            valor: totalCarrinho,
            idempotencyKey: idempotencyKey,
          )
          .timeout(timeoutGateway);

      verificarExpiracaoReserva();

      if (resp.aprovado && resp.transactionId != null) {
        falhasConsecutivas = 0;
        return await _efetivarOuEstornarPorReserva(
          transactionId: resp.transactionId!,
          veioDeReconciliacao: false,
        );
      }

      statusPedido = reservaValida
          ? StatusPedido.aguardandoPagamento
          : StatusPedido.reservaExpirada;
      registrarLog('PAGAMENTO_RECUSADO', resp.statusCode, resp.motivo);
      return ResultadoOperacao(
        sucesso: false,
        mensagemCliente: 'Pagamento não autorizado. Tente outro cartão ou forma de pagamento.',
        statusPedido: statusPedido,
      );
    } on TimeoutException {
      falhasConsecutivas++;
      statusPedido = StatusPedido.aguardandoConfirmacao;
      registrarLog(
        'GATEWAY_TIMEOUT',
        504,
        'Timeout real de ${timeoutGateway.inSeconds}s atingido aguardando gateway',
      );
      _verificarAlertaFalhas();
      return ResultadoOperacao(
        sucesso: false,
        mensagemCliente:
            'O pagamento demorou mais que o esperado (${timeoutGateway.inSeconds}s). Verifique o status do pedido antes de tentar novamente.',
        statusPedido: StatusPedido.aguardandoConfirmacao,
      );
    }
  }

  Future<ResultadoOperacao> reconciliarPagamentoPendente() async {
    verificarExpiracaoReserva();

    if (_chavesProcessadas.containsKey(idempotencyKey)) {
      final anterior = _chavesProcessadas[idempotencyKey]!;
      return ResultadoOperacao(
        sucesso: anterior.sucesso,
        mensagemCliente: 'Transação já reconciliada anteriormente.',
        statusPedido: anterior.statusPedido,
        transactionId: anterior.transactionId,
        veioDeCacheIdempotencia: true,
      );
    }

    registrarLog(
      'RECONCILIACAO_INICIADA',
      102,
      'Consultando status externo para chave $idempotencyKey',
    );

    final resp = await gateway.consultarStatusTransacao(
      idempotencyKey: idempotencyKey,
    );

    verificarExpiracaoReserva();

    if (resp.aprovado && resp.transactionId != null) {
      falhasConsecutivas = 0;
      return await _efetivarOuEstornarPorReserva(
        transactionId: resp.transactionId!,
        veioDeReconciliacao: true,
      );
    }

    registrarLog('RECONCILIACAO_SEM_APROVACAO', resp.statusCode, resp.motivo);

    if (reservaValida) {
      statusPedido = StatusPedido.aguardandoPagamento;
      gerarNovasChaves();
      return const ResultadoOperacao(
        sucesso: false,
        mensagemCliente: 'Nenhuma cobrança aprovada foi encontrada. Você pode tentar pagar novamente.',
        statusPedido: StatusPedido.aguardandoPagamento,
      );
    }

    statusPedido = StatusPedido.reservaExpirada;
    return const ResultadoOperacao(
      sucesso: false,
      mensagemCliente: 'Nenhuma cobrança aprovada foi encontrada e o tempo de reserva expirou.',
      statusPedido: StatusPedido.reservaExpirada,
    );
  }

  Future<ResultadoOperacao> _efetivarOuEstornarPorReserva({
    required String transactionId,
    required bool veioDeReconciliacao,
  }) async {
    ultimoTransactionId = transactionId;

    if (!reservaValida) {
      await gateway.solicitarEstorno(transactionId: transactionId);
      statusPedido = StatusPedido.estornadoAutomatico;
      registrarLog(
        'ESTORNO_AUTOMATICO_RN02',
        200,
        'Aprovação recebida após expiração da reserva. Estorno disparado ($transactionId)',
      );
      final resultado = ResultadoOperacao(
        sucesso: true,
        mensagemCliente: 'O tempo de reserva expirou antes da confirmação. O estorno automático foi solicitado.',
        statusPedido: statusPedido,
        transactionId: transactionId,
      );
      _chavesProcessadas[idempotencyKey] = resultado;
      return resultado;
    }

    _itensReservados.clear();
    _reservaAtivaFlag = false;
    reservaExpiraEm = null;
    statusPedido = veioDeReconciliacao
        ? StatusPedido.reconciliado
        : StatusPedido.recebido;

    registrarLog(
      veioDeReconciliacao ? 'RECONCILIACAO_EFETIVADA' : 'PAGAMENTO_APROVADO',
      200,
      'Pedido efetivado com reserva confirmada ($transactionId)',
    );

    final resultado = ResultadoOperacao(
      sucesso: true,
      mensagemCliente: veioDeReconciliacao
          ? 'Pagamento recuperado automaticamente e pedido enviado à cozinha.'
          : 'Pagamento aprovado! Seu pedido foi enviado à cozinha.',
      statusPedido: statusPedido,
      transactionId: transactionId,
    );
    _chavesProcessadas[idempotencyKey] = resultado;
    return resultado;
  }

  void _verificarAlertaFalhas() {
    if (falhasConsecutivas >= 3 && !alertaCriticoDisparado) {
      alertaCriticoDisparado = true;
      registrarLog(
        'ALERTA_CRITICO_RQ08',
        500,
        '3 falhas consecutivas detectadas no gateway; alerta disparado',
      );
    }
  }

  void limparAlerta() {
    alertaCriticoDisparado = false;
    falhasConsecutivas = 0;
  }
}
