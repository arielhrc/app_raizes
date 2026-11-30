import 'dart:convert';

enum CanalAtendimento { app, totem }

enum CenarioMockGateway { aprovado, recusado, timeout, quedaComReconciliacao }

enum StatusPedido {
  aberto,
  aguardandoPagamento,
  aguardandoConfirmacao,
  aguardandoCaixa,
  recebido,
  reconciliado,
  reservaExpirada,
  estornadoAutomatico,
}

class Unidade {
  final String id;
  final String nome;
  final String descricao;
  final bool cozinhaCompleta;

  const Unidade({
    required this.id,
    required this.nome,
    required this.descricao,
    required this.cozinhaCompleta,
  });
}

class Produto {
  final String id;
  final String nome;
  final double preco;
  final bool requerCozinhaCompleta;
  final bool sazonalJunino;
  int estoque;

  Produto({
    required this.id,
    required this.nome,
    required this.preco,
    required this.estoque,
    this.requerCozinhaCompleta = false,
    this.sazonalJunino = false,
  });
}

class RespostaGateway {
  final bool aprovado;
  final int statusCode;
  final String? transactionId;
  final String motivo;

  const RespostaGateway({
    required this.aprovado,
    required this.statusCode,
    this.transactionId,
    required this.motivo,
  });
}

class ResultadoOperacao {
  final bool sucesso;
  final String mensagemCliente;
  final StatusPedido statusPedido;
  final String? transactionId;
  final bool veioDeCacheIdempotencia;

  const ResultadoOperacao({
    required this.sucesso,
    required this.mensagemCliente,
    required this.statusPedido,
    this.transactionId,
    this.veioDeCacheIdempotencia = false,
  });
}

class LogEvento {
  final String timestamp;
  final String correlationId;
  final String unidadeId;
  final String canal;
  final String evento;
  final int statusCode;
  final String detalhe;

  const LogEvento({
    required this.timestamp,
    required this.correlationId,
    required this.unidadeId,
    required this.canal,
    required this.evento,
    required this.statusCode,
    required this.detalhe,
  });

  String toJson() => jsonEncode({
    'ts': timestamp,
    'correlation_id': correlationId,
    'unidade': unidadeId,
    'canal': canal,
    'evento': evento,
    'status_code': statusCode,
    'detalhe': detalhe,
  });
}
