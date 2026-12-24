/** Textos da página inicial. Os números são os que aparecem nas telas ao lado (fazenda de exemplo). */

export const TITULO = 'Gestão de gado de corte, do curral ao caixa';
export const SUBTITULO =
  'Pesagem, sanidade, custo por arroba, compra, venda e LCDPR num sistema só. Funciona sem sinal no curral.';

/** Textos antigos ainda gravados na configuração: valem como "não configurado". */
const TEXTOS_ANTIGOS = [
  'Tecnologia de Precisão que Transforma sua Produção',
  'O ERP rural completo para gestão de rebanho, frota, financeiro e estoque em uma única plataforma integrada.',
];
export const textoDoAdmin = (configurado: string | null | undefined, padrao: string): string => {
  const t = configurado?.trim();
  return !t || TEXTOS_ANTIGOS.includes(t) ? padrao : t;
};

export const NOTAS_DA_ABERTURA: [string, string][] = [
  [
    'O ganho medido ao lado da meta',
    'Os bois em terminação ganham 1,51 kg por dia para uma meta de 1,40.',
  ],
  [
    'A data em que o lote chega no peso',
    'Projetada com o ganho que a balança mostrou, não com o ganho que se esperava.',
  ],
  [
    'O aviso antes do problema',
    'A terminação vai passar 18 dias do prazo. Dá tempo de mexer no cocho ou na escala.',
  ],
];

export interface Passo {
  data: string;
  titulo: string;
  texto: string;
}
export const HISTORIA: Passo[] = [
  {
    data: '6 de outubro de 2024',
    titulo: 'Nasceu, filho da 0873 com o touro Bacana',
    texto:
      'O parto é lançado no celular, no pasto. O bezerro entra no rebanho já ligado à mãe e ao pai.',
  },
  {
    data: '28 de maio de 2025',
    titulo: 'Desmama com 192 kg',
    texto:
      'O sistema ajusta o peso para 205 dias, 172 kg. Assim dá para comparar bezerros desmamados com idades diferentes e saber quais vacas entregam mais.',
  },
  {
    data: 'Julho a setembro de 2026',
    titulo: 'Na seca, o ganho cai para 0,37 kg por dia',
    texto:
      'A queda aparece na pesagem de setembro, na ficha dele e na média do lote. É a hora de rever o proteinado.',
  },
  {
    data: '2 de outubro de 2026',
    titulo: 'Muda para a terminação',
    texto:
      'A partir daí, cada trato no cocho baixa a ração do estoque e entra no custo dele pelo consumo do lote.',
  },
  {
    data: '2 de dezembro de 2026',
    titulo: '492 kg, com vermífugo no mesmo manejo',
    texto:
      'Ganho de 1,32 kg por dia. A aplicação abre a carência até 30 de dezembro, e até lá o sistema barra o embarque dele para abate.',
  },
  {
    data: '8 de janeiro de 2027',
    titulo: 'Previsão de abate, com o custo na mão',
    texto:
      'R$ 2.786,35 gastos desde o nascimento, R$ 181,72 por arroba produzida. É com esse número que se conversa com o frigorífico.',
  },
];

export interface Perfil {
  id: string;
  nome: string;
  numero: string;
  unidade: string;
  texto: string;
  itens: string[];
  tela: { arquivo: string; largura: number; altura: number; alt: string };
  telaCelular?: { arquivo: string; largura: number; altura: number };
}
export const PERFIS: Perfil[] = [
  {
    id: 'cria',
    nome: 'Cria',
    numero: '81,7%',
    unidade: 'de prenhez na estação',
    texto:
      'São 152 prenhas em 186 matrizes expostas, e ainda faltam 8 no toque. A conta fica pronta durante a estação, não depois dela.',
    itens: [
      'Concepção por touro, por partida de sêmen, por inseminador e por protocolo',
      'Lista de quem precisa repetir o toque e de quem vai parir nos próximos 30 dias',
      'Quilos desmamados por matriz, para decidir o descarte com número',
    ],
    tela: {
      arquivo: 'reproducao',
      largura: 1500,
      altura: 1152,
      alt: 'Tela de reprodução: estação de monta 2026/27 com 186 matrizes expostas, 168 inseminadas, 152 prenhas e taxa de prenhez de 81,7%.',
    },
    telaCelular: { arquivo: 'reproducao-cel', largura: 720, altura: 794 },
  },
  {
    id: 'recria',
    nome: 'Recria',
    numero: '138%',
    unidade: 'da capacidade no Pasto B',
    texto:
      'São 100 UA num pasto que aguenta 73. Os garrotes estão ali há 38 dias, e a Vereda descansa há 24. A tela mostra os dois lado a lado.',
    itens: [
      'Lotação em UA por hectare, com capacidade de águas e capacidade de seca',
      'Dias de ocupação e de descanso de cada pasto, com o alvo do rotacionado',
      'Ganho por lote na janela entre pesagens, com a uniformidade do grupo',
    ],
    tela: {
      arquivo: 'pastos',
      largura: 1500,
      altura: 1395,
      alt: 'Tela de pastos: Pasto B em superlotação com 100,35 de 72,8 UA, Vereda em descanso há 24 dias e Retiro Novo com 57% de ocupação.',
    },
    telaCelular: { arquivo: 'pastos-cel', largura: 720, altura: 849 },
  },
  {
    id: 'engorda',
    nome: 'Engorda e confinamento',
    numero: 'R$ 231,60',
    unidade: 'por arroba produzida no Curral 1',
    texto:
      'Quatro currais, quatro resultados. O Curral 4 gastou R$ 20,80 a mais por arroba, e o fechamento mostra onde: peso de entrada, dias de cocho, ganho e mortes.',
    itens: [
      'Leitura de cocho e sobra de trato lançadas no celular',
      'Custo da arroba produzida separado do que foi pago na compra dos animais',
      'Acerto do abate por carcaça, com rendimento e descontos do frigorífico',
    ],
    tela: {
      arquivo: 'confinamento',
      largura: 1760,
      altura: 761,
      alt: 'Relatório de fechamento de confinamento com quatro currais: ganho médio de 1,471 kg por dia, mortalidade de 1,09%, 3.005 arrobas produzidas e custo por arroba de R$ 231,60 a R$ 252,40.',
    },
  },
  {
    id: 'ciclo-completo',
    nome: 'Ciclo completo',
    numero: '25,7%',
    unidade: 'da receita virou resultado no trimestre',
    texto:
      'Outubro e dezembro fecharam no vermelho, novembro pagou a conta. O resultado sai mês a mês, e gado e insumo comprados só viram custo quando são vendidos ou consumidos.',
    itens: [
      'Resultado por competência ou por caixa, com centro de custo',
      'Custo de cada animal separado por fase: cria, recria e engorda',
      'LCDPR gerado dos mesmos lançamentos, sem planilha à parte',
    ],
    tela: {
      arquivo: 'dre',
      largura: 1500,
      altura: 1519,
      alt: 'Tela de resultado do trimestre: receita líquida de R$ 526.181,13, custos e despesas de R$ 390.787,00 e resultado de R$ 135.394,13, aberto por mês.',
    },
    telaCelular: { arquivo: 'dre-cel', largura: 720, altura: 849 },
  },
];

export const SEM_SINAL = [
  'Pesagem, individual ou do lote inteiro',
  'Vacina, vermífugo e tratamento',
  'Nascimento, toque, inseminação e desmama',
  'Troca de pasto e apartação',
  'Trato, sobra e leitura de cocho',
  'Morte e outras baixas',
  'Abastecimento e checklist das máquinas',
];
export const COM_SINAL = [
  'Contas a pagar e a receber, banco e conciliação',
  'Compras, cotações e notas',
  'Relatórios, resultado e LCDPR',
  'Cadastros de fazenda, usuários e plano',
];

export const EQUIPAMENTOS: [string, string][] = [
  [
    'Celular ou tablet Android',
    'Balança Tru-Test, Gallagher, Coimma ou Digistar por Bluetooth BLE. O bastão que funciona como teclado preenche o brinco eletrônico.',
  ],
  ['Computador, no Chrome ou no Edge', 'Balança por Bluetooth BLE ou por cabo USB.'],
  [
    'iPhone e iPad',
    'O navegador da Apple não deixa conectar a balança. O peso é digitado na mesma tela, e o bastão que funciona como teclado continua valendo.',
  ],
];

export const INSTALAR: [string, string[]][] = [
  [
    'No Android',
    [
      'Abra o Tauze no Chrome e entre com a sua conta.',
      'Toque nos três pontos, no canto de cima.',
      'Escolha "Instalar app" ou "Adicionar à tela inicial".',
    ],
  ],
  [
    'No iPhone',
    [
      'Abra o Tauze no Safari e entre com a sua conta.',
      'Toque em Compartilhar, o quadrado com a seta para cima.',
      'Escolha "Adicionar à Tela de Início".',
    ],
  ],
];

export const MODULOS: [string, string[]][] = [
  [
    'Rebanho',
    [
      'Ficha do animal com histórico, custo e linha do tempo',
      'Lotes com meta de ganho, prazo e peso-alvo',
      'Pesagem em massa, com apartação e manejo na mesma passada',
      'Importação do rebanho por planilha',
      'Evolução e desfrute do rebanho',
    ],
  ],
  [
    'Reprodução',
    [
      'Estação de monta, IATF, monta natural e toque',
      'Previsão de partos e intervalo entre partos',
      'Desmama com peso ajustado a 205 dias',
      'Matrizes falhadas e candidatas a descarte',
    ],
  ],
  [
    'Pastos e nutrição',
    [
      'Capacidade de suporte e pressão de pastejo',
      'Rodízio com dias de ocupação e descanso',
      'Dietas, trato e consumo por cabeça',
      'Leitura de cocho',
    ],
  ],
  [
    'Sanidade',
    [
      'Protocolos e calendário de vacinação',
      'Carência de abate por animal',
      'Baixa do medicamento no estoque, por validade',
    ],
  ],
  [
    'Compra e venda de gado',
    [
      'Entrada com frete, comissão e quarentena',
      'Romaneio de embarque com GTA',
      'Acerto de abate por carcaça e rendimento',
      'Contratos, ponto de equilíbrio e indicadores de mercado',
    ],
  ],
  [
    'Compras e estoque',
    [
      'Solicitação, cotação lado a lado e aprovação',
      'Entrada pela nota do fornecedor',
      'Depósitos, inventário e estoque mínimo',
      'Validade por lote de produto',
    ],
  ],
  [
    'Máquinas',
    [
      'Abastecimento, tanque e consumo por operador',
      'Manutenção preventiva e ordens de serviço',
      'Horas de uso rateadas entre lotes e pastos',
      'Vencimento de documentos e seguros',
    ],
  ],
  [
    'Financeiro',
    [
      'Contas a pagar e a receber, com parcelas e adiantamentos',
      'Conciliação pelo extrato do banco (OFX)',
      'Fluxo de caixa, resultado e crédito rural',
      'LCDPR e Funrural',
    ],
  ],
  [
    'Equipe e controle',
    [
      'Acesso por função e por fazenda',
      'Aprovação de compras e pagamentos por valor',
      'Histórico de quem mudou o quê',
      'Relatórios em PDF e planilha',
    ],
  ],
];

export const COMPARACAO: [string, string, string][] = [
  [
    'Pesagem',
    'Anotada no curral e digitada de novo no escritório',
    'Lançada uma vez, com ou sem sinal, e o ganho do lote já sai calculado',
  ],
  [
    'Compra de gado',
    'Uma planilha para o rebanho, outra para o frete, outra para o boleto',
    'Um lançamento alimenta o rebanho, o custo do animal e as contas a pagar',
  ],
  [
    'Carência',
    'Depende de alguém lembrar a data da aplicação',
    'Contada por animal; embarque para abate é barrado até vencer',
  ],
  [
    'Custo da arroba',
    'Fechado à mão no fim do ano, quando dá',
    'Atualizado a cada trato, vacina, diesel e diária lançados',
  ],
  [
    'Venda',
    'Romaneio num bloco, valor no caderno',
    'O embarque baixa o rebanho e gera a conta a receber',
  ],
  ['LCDPR', 'Montado às pressas na época da declaração', 'Pronto a partir dos seus lançamentos'],
];

export const PRIMEIROS_DIAS: [string, string, string][] = [
  [
    'No primeiro dia',
    'Traga o rebanho',
    'Importe os animais da sua planilha ou cadastre só os lotes que quer acompanhar.',
  ],
  [
    'Na primeira semana',
    'Leve para o curral',
    'Faça uma pesagem e um manejo pelo celular. O ganho aparece a partir da segunda pesagem.',
  ],
  [
    'Até o 14º dia',
    'Confira o dinheiro',
    'Lance as contas do mês e veja quanto custou a arroba e o que sobrou.',
  ],
];
