import 'dart:async';

import 'package:flutter/material.dart';

import 'application/pedido_service.dart';
import 'domain/models.dart';
import 'domain/payment_gateway.dart';

void main() {
  runApp(const RaizesApp());
}

class RaizesApp extends StatelessWidget {
  const RaizesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Raízes do Nordeste',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFC85A17)),
        scaffoldBackgroundColor: const Color(0xFFFDF8F4),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final MockPaymentGateway gateway;
  late final PedidoService service;

  int tela = 1;
  bool exibirPainelQa = false;
  bool usarTimeoutDemo3s = true;
  bool carregando = false;
  bool querCpfNota = false;
  bool aceitouLgpd = false;

  String? mensagemTela;
  bool mensagemEhErro = false;

  final apelidoCtrl = TextEditingController();
  final cpfNotaCtrl = TextEditingController();
  final emailCtrl = TextEditingController();
  Timer? tickerReserva;

  @override
  void initState() {
    super.initState();
    gateway = MockPaymentGateway(atrasoTimeout: const Duration(seconds: 4));
    service = PedidoService(
      gateway: gateway,
      timeoutGateway: const Duration(seconds: 3),
    );
    tickerReserva = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final expirouAgora = service.verificarExpiracaoReserva();
      if (expirouAgora) {
        setState(() {
          definirAviso(
            'O tempo de reserva de 5 minutos expirou e os itens voltaram ao estoque.',
            erro: true,
          );
        });
      } else if (service.reservaValida) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    tickerReserva?.cancel();
    apelidoCtrl.dispose();
    cpfNotaCtrl.dispose();
    emailCtrl.dispose();
    super.dispose();
  }

  bool get modoTotem => service.canalAtual == CanalAtendimento.totem;

  void configurarTimeout(bool demo3s) {
    setState(() {
      usarTimeoutDemo3s = demo3s;
      service.timeoutGateway = Duration(seconds: demo3s ? 3 : 15);
      gateway.atrasoTimeout = Duration(seconds: demo3s ? 4 : 16);
    });
  }

  void definirAviso(String? texto, {bool erro = false}) {
    mensagemTela = texto;
    mensagemEhErro = erro;
  }

  Future<void> executarPagamento() async {
    setState(() {
      carregando = true;
      definirAviso(null);
    });

    final resultado = await service.processarPagamento();
    if (!mounted) return;

    setState(() {
      carregando = false;
      definirAviso(resultado.mensagemCliente, erro: !resultado.sucesso);
      if (resultado.sucesso) {
        tela = modoTotem ? 5 : 6;
      }
    });
  }

  Future<void> executarReconciliacao() async {
    setState(() {
      carregando = true;
      definirAviso(null);
    });

    final resultado = await service.reconciliarPagamentoPendente();
    if (!mounted) return;

    setState(() {
      carregando = false;
      definirAviso(resultado.mensagemCliente, erro: !resultado.sucesso);
      if (resultado.sucesso) {
        tela = modoTotem ? 5 : 6;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Colors.white,
        title: Text(
          exibirPainelQa
              ? 'Painel de Testes (QA)'
              : '${modoTotem ? 'Modo Totem' : 'Modo App'} - Tela $tela',
        ),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {
                exibirPainelQa = !exibirPainelQa;
              });
            },
            child: Text(
              exibirPainelQa ? 'Voltar ao Cliente' : 'Painel QA',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (service.modoOffline)
            Container(
              width: double.infinity,
              color: Colors.amber.shade700,
              padding: const EdgeInsets.all(8),
              child: Text(
                modoTotem
                    ? 'Sem conexão com a internet. Pedidos no totem seguem com pagamento no caixa.'
                    : 'Você está sem conexão com a internet. Pedidos online estão indisponíveis no momento.',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: modoTotem ? 860 : 480),
                child: exibirPainelQa
                    ? buildPainelQa()
                    : renderizarTelaCliente(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildPainelQa() {
    final telasDisponiveis = modoTotem ? [1, 2, 3, 4, 5] : [1, 2, 3, 4, 5, 6];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Controles de Simulação e Diagnóstico (separados da visão do cliente)',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        if (service.alertaCriticoDisparado)
          Container(
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.only(bottom: 12),
            color: Colors.red.shade800,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text(
                    'ALERTA (RQ-08): 3 falhas consecutivas registradas no gateway.',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => service.limparAlerta()),
                  child: const Text(
                    'Limpar',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Canal e Navegação Direta',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    ElevatedButton(
                      onPressed: () => setState(() {
                        service.canalAtual = CanalAtendimento.app;
                        tela = 1;
                        exibirPainelQa = false;
                      }),
                      child: const Text('Modo App'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => setState(() {
                        service.canalAtual = CanalAtendimento.totem;
                        tela = 1;
                        exibirPainelQa = false;
                      }),
                      child: const Text('Modo Totem'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: telasDisponiveis
                      .map(
                        (n) => OutlinedButton(
                          onPressed: () => setState(() {
                            tela = n;
                            exibirPainelQa = false;
                          }),
                          child: Text('Tela $n'),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Cenário do Mock de Pagamento',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                RadioListTile<CenarioMockGateway>(
                  dense: true,
                  title: const Text('Aprovado (200)'),
                  value: CenarioMockGateway.aprovado,
                  groupValue: gateway.cenario,
                  onChanged: (v) => setState(() => gateway.cenario = v!),
                ),
                RadioListTile<CenarioMockGateway>(
                  dense: true,
                  title: const Text('Recusado (402)'),
                  value: CenarioMockGateway.recusado,
                  groupValue: gateway.cenario,
                  onChanged: (v) => setState(() => gateway.cenario = v!),
                ),
                RadioListTile<CenarioMockGateway>(
                  dense: true,
                  title: const Text(
                    'Timeout comum (504 — sem cobrança externa)',
                  ),
                  value: CenarioMockGateway.timeout,
                  groupValue: gateway.cenario,
                  onChanged: (v) => setState(() => gateway.cenario = v!),
                ),
                RadioListTile<CenarioMockGateway>(
                  dense: true,
                  title: const Text(
                    'Queda após aprovação externa (504 — reconciliável)',
                  ),
                  value: CenarioMockGateway.quedaComReconciliacao,
                  groupValue: gateway.cenario,
                  onChanged: (v) => setState(() => gateway.cenario = v!),
                ),
                const Divider(),
                SwitchListTile(
                  dense: true,
                  title: const Text(
                    'Usar timeout rápido de 3s para demonstração',
                  ),
                  subtitle: Text(
                    usarTimeoutDemo3s
                        ? 'Ativo: timeout real de 3s (mock demora 4s). Produção usa 15s.'
                        : 'Desativado: timeout real de 15s (mock demora 16s).',
                  ),
                  value: usarTimeoutDemo3s,
                  onChanged: configurarTimeout,
                ),
                SwitchListTile(
                  dense: true,
                  title: const Text(
                    'Simular queda de internet (Modo Degradado)',
                  ),
                  value: service.modoOffline,
                  onChanged: (v) =>
                      setState(() => service.alternarModoOffline(v)),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Ações de Teste e Rastreamento',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  'Correlation-ID: ${service.correlationId}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Idempotency-Key: ${service.idempotencyKey}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Status interno: ${service.statusPedido.name}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Chamadas ao gateway: ${gateway.chamadasPagamento} | Estornos: ${gateway.chamadasEstorno}',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () =>
                          setState(() => service.forcarExpiracaoReserva()),
                      child: const Text('Forçar expiração da reserva'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        await executarReconciliacao();
                        setState(() => exibirPainelQa = false);
                      },
                      child: const Text('Disparar Reconciliação (RN-02)'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        await executarPagamento();
                        setState(() => exibirPainelQa = false);
                      },
                      child: const Text(
                        'Reenviar mesma chave (Idempotência/Bloqueio)',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        service.resetarCardapio();
                        definirAviso(null);
                      }),
                      child: const Text('Resetar estoque'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Logs Estruturados em JSON (sem dados pessoais):',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(10),
          color: Colors.grey.shade900,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: service.logs.isEmpty
                ? [
                    const Text(
                      'Nenhum evento registrado ainda.',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ]
                : service.logs
                      .take(8)
                      .map(
                        (log) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            log.toJson(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                      )
                      .toList(),
          ),
        ),
      ],
    );
  }

  Widget renderizarTelaCliente() {
    if (modoTotem) {
      switch (tela) {
        case 1:
          return telaTotemCardapio();
        case 2:
          return telaTotemConfirmacao();
        case 3:
          return telaTotemCaixa();
        case 4:
          return telaPagamento();
        case 5:
          return telaStatus();
        default:
          return telaTotemCardapio();
      }
    }

    switch (tela) {
      case 1:
        return telaAppUnidade();
      case 2:
        return telaAppCardapio();
      case 3:
        return telaAppCarrinho();
      case 4:
        return telaAppLgpd();
      case 5:
        return telaPagamento();
      case 6:
        return telaStatus();
      default:
        return telaAppUnidade();
    }
  }

  Widget caixaMensagem() {
    if (mensagemTela == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      color: mensagemEhErro ? Colors.red.shade100 : Colors.green.shade100,
      child: Text(
        mensagemTela!,
        style: TextStyle(
          color: mensagemEhErro ? Colors.red.shade900 : Colors.green.shade900,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget telaAppUnidade() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Escolha a unidade',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        ...service.unidades.map((u) {
          return Card(
            child: ListTile(
              title: Text(u.nome),
              subtitle: Text(u.descricao),
              trailing: Text(
                u.id == service.unidadeAtual.id ? 'Atual' : 'Selecionar',
              ),
              onTap: () {
                setState(() {
                  service.selecionarUnidade(u);
                  definirAviso(null);
                  tela = 2;
                });
              },
            ),
          );
        }),
      ],
    );
  }

  Widget telaAppCardapio() {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Cardápio - ${service.unidadeAtual.nome}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              caixaMensagem(),
              ...service.cardapio.map((p) {
                final indisponivel =
                    p.requerCozinhaCompleta &&
                    !service.unidadeAtual.cozinhaCompleta;
                final qtd = service.carrinho[p.id] ?? 0;
                return Card(
                  child: ListTile(
                    title: Text(
                      p.sazonalJunino ? '${p.nome} (Sazonal Junino)' : p.nome,
                    ),
                    subtitle: Text(
                      indisponivel
                          ? 'Indisponível nesta unidade'
                          : 'R\$ ${p.preco.toStringAsFixed(2)} • Disponíveis: ${p.estoque}',
                    ),
                    trailing: ElevatedButton(
                      onPressed: () {
                        setState(() {
                          final erro = service.adicionarItem(p);
                          definirAviso(erro, erro: erro != null);
                        });
                      },
                      child: Text(qtd > 0 ? '+ ($qtd)' : 'Adicionar'),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        if (service.quantidadeItens > 0)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: Colors.white,
            child: ElevatedButton(
              onPressed: () {
                setState(() {
                  final erroReserva = service.iniciarReserva();
                  if (erroReserva != null) {
                    definirAviso(erroReserva, erro: true);
                    return;
                  }
                  definirAviso(null);
                  tela = 3;
                });
              },
              child: Text(
                'Ver carrinho (${service.quantidadeItens}) • R\$ ${service.totalCarrinho.toStringAsFixed(2)}',
              ),
            ),
          ),
      ],
    );
  }

  Widget telaAppCarrinho() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Seu carrinho',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        caixaMensagem(),
        Container(
          padding: const EdgeInsets.all(10),
          color: service.reservaValida
              ? Colors.green.shade100
              : Colors.red.shade100,
          child: Text(
            service.reservaValida
                ? 'Seus itens estão reservados por ${service.segundosRestantesReserva} segundos.'
                : 'O tempo de reserva expirou. Volte ao cardápio para atualizar seu pedido.',
          ),
        ),
        const SizedBox(height: 10),
        ...service.carrinho.entries.map((e) {
          final p = service.cardapio.firstWhere((item) => item.id == e.key);
          return ListTile(
            dense: true,
            title: Text('${e.value}x ${p.nome}'),
            trailing: Text('R\$ ${(p.preco * e.value).toStringAsFixed(2)}'),
          );
        }),
        const Divider(),
        ListTile(
          title: const Text(
            'Total',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          trailing: Text(
            'R\$ ${service.totalCarrinho.toStringAsFixed(2)}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: apelidoCtrl,
          decoration: const InputDecoration(
            labelText: 'Nome ou apelido para chamada no balcão',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: querCpfNota,
          title: const Text('Incluir CPF na nota fiscal (obrigação legal)'),
          onChanged: (v) => setState(() => querCpfNota = v ?? false),
        ),
        if (querCpfNota)
          TextField(
            controller: cpfNotaCtrl,
            decoration: const InputDecoration(
              labelText: 'CPF (usado apenas para emissão da nota)',
              border: OutlineInputBorder(),
            ),
          ),
        const SizedBox(height: 14),
        ElevatedButton(
          onPressed: () {
            if (apelidoCtrl.text.trim().isEmpty) {
              setState(
                () => definirAviso(
                  'Informe um nome ou apelido para chamada.',
                  erro: true,
                ),
              );
              return;
            }
            setState(() {
              definirAviso(null);
              tela = 4;
            });
          },
          child: const Text('Continuar'),
        ),
      ],
    );
  }

  Widget telaAppLgpd() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Programa de Fidelidade e Privacidade',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        caixaMensagem(),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Termo de Consentimento (v1.0)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Finalidade: seu e-mail e histórico de consumo serão utilizados apenas para contabilizar pontos e conceder descontos progressivos. Os relatórios da matriz são anonimizados.',
                ),
                const SizedBox(height: 6),
                const Text(
                  'Retenção e revogação: os dados permanecem ativos enquanto você participar do programa ou por até 12 meses de inatividade. Você pode revogar este consentimento a qualquer momento em Configurações > Privacidade ou pelo e-mail privacidade@raizesdonordeste.com.br.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: aceitouLgpd,
                  title: const Text(
                    'Concordo com o uso dos meus dados para o Programa de Fidelidade',
                  ),
                  onChanged: (v) => setState(() => aceitouLgpd = v ?? false),
                ),
                if (aceitouLgpd)
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'E-mail para acumular pontos',
                      border: OutlineInputBorder(),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        ElevatedButton(
          onPressed: () {
            final erroValidacao = service.validarConsentimentoLgpd(
              aceitouFidelidade: aceitouLgpd,
              email: emailCtrl.text,
            );
            if (erroValidacao != null) {
              setState(() => definirAviso(erroValidacao, erro: true));
              return;
            }
            setState(() {
              definirAviso(null);
              tela = 5;
            });
          },
          child: Text(
            aceitouLgpd
                ? 'Ir para pagamento com fidelidade'
                : 'Seguir sem fidelidade',
          ),
        ),
      ],
    );
  }

  Widget telaPagamento() {
    final pendenteReconciliacao =
        service.statusPedido == StatusPedido.aguardandoConfirmacao;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Pagamento',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        caixaMensagem(),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cliente: ${apelidoCtrl.text.isEmpty ? "Visitante" : apelidoCtrl.text}',
                ),
                const SizedBox(height: 4),
                Text(
                  'Total a pagar: R\$ ${service.totalCarrinho.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'O pagamento é processado por serviço externo. Nenhum dado de cartão é armazenado neste aplicativo.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (carregando)
          const Center(
            child: Column(
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 10),
                Text('Aguardando confirmação do pagamento...'),
              ],
            ),
          )
        else ...[
          ElevatedButton(
            onPressed: pendenteReconciliacao ? null : executarPagamento,
            child: Text(
              pendenteReconciliacao
                  ? 'Pagamento pendente de verificação'
                  : 'Pagar agora',
            ),
          ),
          if (pendenteReconciliacao) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: executarReconciliacao,
              child: const Text('Verificar status do pagamento'),
            ),
          ],
        ],
      ],
    );
  }

  Widget telaStatus() {
    final estornado = service.statusPedido == StatusPedido.estornadoAutomatico;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Status do Pedido',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        caixaMensagem(),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  estornado
                      ? 'Pedido cancelado com estorno automático'
                      : 'Pedido confirmado para preparo',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text('Unidade: ${service.unidadeAtual.nome}'),
                if (service.ultimoTransactionId != null)
                  Text('Comprovante externo: ${service.ultimoTransactionId}'),
                Text(
                  aceitouLgpd && !estornado
                      ? 'Pontos creditados: +${service.totalCarrinho.floor()} pontos'
                      : 'Pedido sem pontuação de fidelidade',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        ElevatedButton(
          onPressed: () {
            setState(() {
              service.iniciarNovoPedido();
              definirAviso(null);
              tela = 1;
            });
          },
          child: const Text('Fazer novo pedido'),
        ),
      ],
    );
  }

  Widget telaTotemCardapio() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Autoatendimento - ${service.unidadeAtual.nome}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              caixaMensagem(),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 120,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemCount: service.cardapio.length,
            itemBuilder: (context, i) {
              final p = service.cardapio[i];
              final qtd = service.carrinho[p.id] ?? 0;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        p.nome,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'R\$ ${p.preco.toStringAsFixed(2)} (${p.estoque} un.)',
                          ),
                          ElevatedButton(
                            onPressed: () {
                              setState(() {
                                final erro = service.adicionarItem(p);
                                definirAviso(erro, erro: erro != null);
                              });
                            },
                            child: Text(qtd > 0 ? '($qtd)' : '+'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          color: Colors.white,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total: R\$ ${service.totalCarrinho.toStringAsFixed(2)} (${service.quantidadeItens} itens)',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              ElevatedButton(
                onPressed: service.quantidadeItens == 0
                    ? null
                    : () {
                        setState(() {
                          final erroReserva = service.iniciarReserva();
                          if (erroReserva != null) {
                            definirAviso(erroReserva, erro: true);
                            return;
                          }
                          definirAviso(null);
                          tela = 2;
                        });
                      },
                child: const Text('Confirmar pedido'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget telaTotemConfirmacao() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Confirmação do Pedido',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        caixaMensagem(),
        ...service.carrinho.entries.map((e) {
          final p = service.cardapio.firstWhere((item) => item.id == e.key);
          return ListTile(
            title: Text('${e.value}x ${p.nome}'),
            trailing: Text('R\$ ${(p.preco * e.value).toStringAsFixed(2)}'),
          );
        }),
        const Divider(),
        TextField(
          controller: apelidoCtrl,
          decoration: const InputDecoration(
            labelText: 'Nome para chamar no painel (opcional)',
            border: OutlineInputBorder(),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: aceitouLgpd,
          title: const Text(
            'Participar do programa de fidelidade (aceite LGPD v1.0)',
          ),
          onChanged: (v) => setState(() => aceitouLgpd = v ?? false),
        ),
        if (aceitouLgpd)
          TextField(
            controller: emailCtrl,
            decoration: const InputDecoration(
              labelText: 'E-mail para acumular pontos',
              border: OutlineInputBorder(),
            ),
          ),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: () {
            final erroLgpd = service.validarConsentimentoLgpd(
              aceitouFidelidade: aceitouLgpd,
              email: emailCtrl.text,
            );
            if (erroLgpd != null) {
              setState(() => definirAviso(erroLgpd, erro: true));
              return;
            }
            if (service.modoOffline) {
              setState(() {
                final res = service.confirmarNoTotemOffline();
                definirAviso(res.mensagemCliente);
                tela = 3;
              });
            } else {
              setState(() {
                definirAviso(null);
                tela = 4;
              });
            }
          },
          child: Text(
            service.modoOffline
                ? 'Gerar senha para pagar no caixa'
                : 'Ir para pagamento',
          ),
        ),
      ],
    );
  }

  Widget telaTotemCaixa() {
    return Center(
      child: Card(
        margin: const EdgeInsets.all(20),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Pagamento no Caixa',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              const Text(
                'O pagamento online está temporariamente indisponível. Apresente a senha abaixo no caixa para pagar:',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 14,
                ),
                color: Colors.amber.shade100,
                child: Text(
                  service.senhaLocal.isEmpty ? 'LOC-042' : service.senhaLocal,
                  style: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Total: R\$ ${service.totalCarrinho.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'Pedido registrado localmente para sincronização automática.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
