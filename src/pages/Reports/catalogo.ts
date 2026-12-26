/**
 * Catálogo de relatórios. Regra (REL-01): só entra aqui o que existe, com o nome do que de fato abre.
 * O `id` é a chave do handler em `hooks/report-handlers/index.ts`; os números são os ids antigos dos relatórios que
 * continuaram, para não perder favoritos e histórico de quem já usava. Relatório novo usa id por extenso.
 */
import {
  Activity,
  BarChart3,
  ClipboardList,
  DollarSign,
  FileText,
  HeartPulse,
  Layers,
  Package,
  Settings,
  Shield,
  ShoppingCart,
  Target,
  TrendingUp,
  Truck,
  type LucideIcon,
} from 'lucide-react';
import { TIPOS_MANEJO } from '../../constants/sanidade';
import { STATUS_OS } from '../../utils/manutencaoFrota';
import { nomeDoPapel, type PapelNoPlantel } from '../../utils/haras';
import { planoTemModulo } from '../../utils/planModules';

type CategoriaRelatorio = 'livestock' | 'haras' | 'finance' | 'fleet' | 'supply' | 'sales' | 'gov';

export interface RelatorioCatalogo {
  id: string;
  title: string;
  category: CategoriaRelatorio;
  icon: LucideIcon;
  desc: string;
  color: string;
  categoryLabel: string;
  tags: string[];
  filtros?: FiltroRelatorio[];
  /** O resumo é a posição geral de hoje: com filtro ou período ele não descreve as linhas, então não aparece. */
  resumoSemFiltro?: boolean;
  /** Não separa por fazenda: o documento diz isso em vez de levar o nome da fazenda escolhida. */
  daEmpresa?: boolean;
  /** Além da permissão da categoria, esta. */
  permissao?: string;
}

/** Só entra filtro que a lista, o resumo, a planilha e o PDF respeitam. */
export interface FiltroRelatorio {
  id: string;
  tipo: 'busca' | 'opcao' | 'lote' | 'conta' | 'maquina';
  rotulo: string;
  opcoes?: { valor: string; rotulo: string }[];
  /** Texto da escolha vazia; sem ele, "Todos". */
  vazio?: string;
}

const igual = (valor: string) => ({ valor, rotulo: valor });

const PECUARIA = {
  category: 'livestock' as const,
  color: '#10b981',
  categoryLabel: 'PECUÁRIA',
};
const PAPEIS_DO_PLANTEL: PapelNoPlantel[] = [
  'garanhao',
  'doadora',
  'matriz',
  'receptora',
  'potro',
  'outro',
  'lida',
];
const HARAS = { category: 'haras' as const, color: '#166534', categoryLabel: 'HARAS' };
const FINANCEIRO = {
  category: 'finance' as const,
  color: '#3b82f6',
  categoryLabel: 'FINANCEIRO',
  tags: ['Financeiro'],
};
const FROTA = { category: 'fleet' as const, color: '#6366f1', categoryLabel: 'FROTA' };
const SUPRIMENTOS = {
  category: 'supply' as const,
  color: '#f59e0b',
  categoryLabel: 'SUPRIMENTOS',
};

export const CATALOGO_RELATORIOS: RelatorioCatalogo[] = [
  {
    ...PECUARIA,
    id: '1',
    filtros: [
      { id: 'searchTerm', tipo: 'busca', rotulo: 'Brinco' },
      { id: 'lote', tipo: 'lote', rotulo: 'Lote' },
    ],
    title: 'Ganho de Peso (GMD)',
    icon: Activity,
    desc: 'Cada pesagem com a anterior do mesmo animal, o ganho e o GMD entre as duas.',
    tags: ['Zootécnico', 'Operacional'],
  },
  {
    ...PECUARIA,
    id: '2',
    title: 'Pastos e Lotação',
    icon: Layers,
    desc: 'Lista de pastos com área, capacidade e lotação atual em UA.',
    tags: ['Zootécnico', 'Operacional'],
  },
  {
    ...PECUARIA,
    id: '3',
    filtros: [
      { id: 'searchTerm', tipo: 'busca', rotulo: 'Brinco, raça ou categoria' },
      { id: 'lote', tipo: 'lote', rotulo: 'Lote' },
      {
        id: 'status',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: [
          { valor: 'ATIVO', rotulo: 'Ativos' },
          { valor: 'QUARENTENA', rotulo: 'Em quarentena' },
          { valor: 'VENDIDO', rotulo: 'Vendidos' },
          { valor: 'ABATIDO', rotulo: 'Abatidos' },
          { valor: 'MORTO', rotulo: 'Mortos' },
        ],
      },
      {
        id: 'sexo',
        tipo: 'opcao',
        rotulo: 'Sexo',
        opcoes: [
          { valor: 'M', rotulo: 'Machos' },
          { valor: 'F', rotulo: 'Fêmeas' },
        ],
      },
    ],
    resumoSemFiltro: true,
    title: 'Inventário do Rebanho',
    icon: ClipboardList,
    desc: 'Lista de animais com lote, peso e situação. Inclui os que já saíram (vendidos, abatidos e mortos).',
    tags: ['Zootécnico', 'Operacional'],
  },
  {
    ...PECUARIA,
    id: '4',
    filtros: [
      { id: 'searchTerm', tipo: 'busca', rotulo: 'Brinco, lote ou produto' },
      {
        id: 'tipo',
        tipo: 'opcao',
        rotulo: 'Tipo',
        opcoes: TIPOS_MANEJO.map((t) => ({ valor: t.value, rotulo: t.label })),
      },
      {
        id: 'onlyBlocked',
        tipo: 'opcao',
        rotulo: 'Carência',
        opcoes: [{ valor: 'sim', rotulo: 'Só em carência hoje' }],
      },
    ],
    resumoSemFiltro: true,
    title: 'Manejos Sanitários',
    icon: Activity,
    desc: 'Vacinas, medicamentos e carências lançados no rebanho.',
    tags: ['Zootécnico', 'Operacional'],
  },
  {
    ...PECUARIA,
    id: '5',
    filtros: [
      {
        id: 'tab',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: [
          { valor: 'ATIVOS', rotulo: 'Ativos' },
          { valor: 'HISTORICO', rotulo: 'Encerrados' },
        ],
      },
    ],
    resumoSemFiltro: true,
    title: 'Confinamento',
    icon: Target,
    desc: 'Currais com lote, cabeças, datas e ganho de peso.',
    tags: ['Zootécnico', 'Operacional'],
  },
  {
    ...PECUARIA,
    id: 'inventario-categoria',
    title: 'Inventário por Categoria',
    icon: ClipboardList,
    desc: 'Cabeças, peso e @ por categoria em uma data. Serve para banco, sócio e balanço.',
    tags: ['Zootécnico'],
  },
  {
    ...PECUARIA,
    id: 'movimentacao-rebanho',
    title: 'Movimentação do Rebanho',
    icon: TrendingUp,
    desc: 'Entradas e saídas do período por data, sexo e idade, com GTA, nota e origem ou destino.',
    tags: ['Zootécnico'],
    filtros: [
      {
        id: 'tipo',
        tipo: 'opcao',
        rotulo: 'Movimento',
        opcoes: [
          { valor: 'entrada', rotulo: 'Só entradas' },
          { valor: 'saida', rotulo: 'Só saídas' },
          ...['Nascimento', 'Compra', 'Venda', 'Abate', 'Morte'].map(igual),
        ],
      },
    ],
  },
  {
    ...PECUARIA,
    id: 'ganho-por-lote',
    title: 'Ganho de Peso por Lote',
    icon: Activity,
    desc: 'GMD medido de cada lote no período contra a meta do lote.',
    tags: ['Zootécnico'],
  },
  {
    ...PECUARIA,
    id: 'fechamento-confinamento',
    title: 'Fechamento de Confinamento',
    icon: Target,
    desc: 'Ciclos encerrados no período com GMD, mortes, @ produzidas e custo por @.',
    tags: ['Zootécnico'],
    filtros: [{ id: 'searchTerm', tipo: 'busca', rotulo: 'Curral ou lote' }],
  },
  {
    ...PECUARIA,
    id: 'evolucao-desfrute',
    title: 'Evolução do Rebanho e Desfrute',
    icon: TrendingUp,
    desc: 'Início, entradas, saídas e fim por categoria, com desfrute e mortalidade do período.',
    tags: ['Zootécnico'],
  },
  {
    ...PECUARIA,
    id: 'desmama',
    filtros: [{ id: 'searchTerm', tipo: 'busca', rotulo: 'Brinco' }],
    title: 'Desmama',
    icon: Activity,
    desc: 'Crias desmamadas no período, com o peso à desmama e o peso ajustado à idade padrão da criação.',
    tags: ['Zootécnico'],
  },
  {
    ...PECUARIA,
    id: 'carencia-vigente',
    filtros: [{ id: 'searchTerm', tipo: 'busca', rotulo: 'Brinco ou manejo' }],
    title: 'Carência Vigente',
    icon: Shield,
    desc: 'Animais que hoje não podem ser embarcados e quando cada um libera.',
    tags: ['Zootécnico'],
  },
  {
    ...HARAS,
    id: 'haras-estacao',
    permissao: 'bovinocultura_reproducao',
    filtros: [{ id: 'searchTerm', tipo: 'busca', rotulo: 'Égua ou garanhão' }],
    resumoSemFiltro: true,
    title: 'Estação de Monta do Haras',
    icon: HeartPulse,
    desc: 'Cada égua com o garanhão, o último exame, o parto previsto e o próximo passo.',
    tags: ['Zootécnico', 'Operacional'],
  },
  {
    ...HARAS,
    id: 'haras-plantel',
    permissao: 'bovinocultura_animais',
    filtros: [
      { id: 'searchTerm', tipo: 'busca', rotulo: 'Nome, raça ou registro' },
      {
        id: 'papel',
        tipo: 'opcao',
        rotulo: 'Função',
        opcoes: PAPEIS_DO_PLANTEL.map((p) => ({ valor: p, rotulo: nomeDoPapel(p) })),
        vazio: 'Todos da criação',
      },
    ],
    title: 'Plantel do Haras',
    icon: ClipboardList,
    desc: 'Cavalos da criação com função, registro, pai, mãe e dono. Os da lida entram pelo filtro.',
    tags: ['Zootécnico'],
  },
  {
    ...HARAS,
    id: 'haras-pendencias',
    permissao: 'bovinocultura_animais',
    filtros: [{ id: 'searchTerm', tipo: 'busca', rotulo: 'Animal, associação ou dono' }],
    resumoSemFiltro: true,
    title: 'Pendências de Registro',
    icon: FileText,
    desc: 'O que falta enviar a cada associação, animal por animal, com o prazo.',
    tags: ['Operacional'],
  },
  {
    ...FINANCEIRO,
    id: '6',
    title: 'Fluxo de Caixa',
    icon: DollarSign,
    desc: 'Entradas, saídas e saldo por data de vencimento e baixa (regime de caixa).',
  },
  {
    ...FINANCEIRO,
    id: '31',
    title: 'DRE Gerencial (competência)',
    icon: DollarSign,
    desc: 'Resultado por competência no período escolhido (sem escolha, do início do ano até hoje): gado e insumo só viram custo quando vendidos ou consumidos.',
  },
  {
    ...FINANCEIRO,
    id: 'contas-pagar',
    filtros: [
      { id: 'search', tipo: 'busca', rotulo: 'Descrição, documento ou fornecedor' },
      {
        id: 'status',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: [
          { valor: 'PENDENTE', rotulo: 'Em aberto' },
          { valor: 'ATRASADO', rotulo: 'Vencidos' },
          { valor: 'PAGO', rotulo: 'Pagos' },
        ],
      },
    ],
    resumoSemFiltro: true,
    title: 'Contas a Pagar',
    icon: BarChart3,
    desc: 'Títulos a pagar com fornecedor, vencimento, valor e situação.',
  },
  {
    ...FINANCEIRO,
    id: 'contas-receber',
    filtros: [
      { id: 'search', tipo: 'busca', rotulo: 'Descrição, documento ou cliente' },
      {
        id: 'status',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: [
          { valor: 'PENDENTE', rotulo: 'Em aberto' },
          { valor: 'ATRASADO', rotulo: 'Vencidos' },
          { valor: 'RECEBIDO', rotulo: 'Recebidos' },
        ],
      },
    ],
    resumoSemFiltro: true,
    title: 'Contas a Receber',
    icon: BarChart3,
    desc: 'Títulos a receber com cliente, vencimento, valor e situação.',
  },
  {
    ...FINANCEIRO,
    id: 'extrato-por-conta',
    filtros: [{ id: 'contaId', tipo: 'conta', rotulo: 'Conta' }],
    daEmpresa: true,
    title: 'Extrato por Conta (fechamento)',
    icon: DollarSign,
    desc: 'Saldo inicial, movimentos e saldo final de cada conta no período, com aviso se o saldo cadastrado não bater.',
  },
  {
    ...FINANCEIRO,
    id: 'razao-categoria',
    title: 'Razão por Categoria e Centro de Custo',
    icon: BarChart3,
    desc: 'O que foi recebido e pago no período, por categoria e por centro de custo.',
  },
  {
    ...FINANCEIRO,
    id: 'inadimplencia',
    title: 'Inadimplência por Idade',
    icon: BarChart3,
    desc: 'Contas a receber em aberto por cliente, em faixas de atraso (posição de hoje).',
  },
  {
    ...FINANCEIRO,
    id: 'fluxo-previsto-realizado',
    title: 'Fluxo de Caixa Mensal: Previsto x Realizado',
    icon: BarChart3,
    desc: 'Por mês: o que vencia (previsto) contra o que foi pago e recebido (realizado), com saldo e acumulado.',
  },
  {
    ...FINANCEIRO,
    id: 'resultado-lote-vendido',
    title: 'Resultado por Lote Vendido',
    icon: TrendingUp,
    desc: 'Receita, custo e margem acumulados dos lotes que já tiveram venda (mesma conta da tela Custo por lote).',
  },
  {
    ...FINANCEIRO,
    id: 'posicao-financiamentos',
    title: 'Posição de Financiamentos',
    icon: DollarSign,
    desc: 'Saldo devedor, próxima parcela e juros do ano de cada financiamento ativo.',
  },
  {
    ...FINANCEIRO,
    id: 'extrato-bancario',
    title: 'Contas Bancárias',
    icon: DollarSign,
    desc: 'Contas cadastradas e o saldo atual de cada uma.',
  },
  {
    ...FROTA,
    id: '10',
    title: 'Custo da Frota',
    icon: Truck,
    desc: 'Combustível, manutenção e depreciação por máquina, e o custo por hora ou km.',
    tags: ['Logística', 'Operacional'],
  },
  {
    ...FROTA,
    id: '11',
    title: 'Consumo de Diesel',
    icon: BarChart3,
    desc: 'Consumo L/h (ou km/L) de tanque cheio a tanque cheio, por operador e máquina, contra a meta.',
    tags: ['Operacional'],
  },
  {
    ...FROTA,
    id: '12',
    title: 'Plano de Manutenção Preventiva',
    icon: Settings,
    desc: 'Serviços do plano por máquina: vencidos, a vencer e em dia.',
    tags: ['Operacional'],
  },
  {
    ...FROTA,
    id: '29',
    filtros: [
      { id: 'maquina', tipo: 'maquina', rotulo: 'Máquina' },
      {
        id: 'status',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: STATUS_OS.map((s) => ({ valor: s.id, rotulo: s.rotulo })),
      },
    ],
    title: 'Ordens de Serviço da Frota',
    icon: Settings,
    desc: 'Lista de manutenções com tipo, status e custo, e disponibilidade da frota.',
    tags: ['Logística', 'Operacional'],
  },
  {
    ...FROTA,
    id: '30',
    filtros: [{ id: 'maquina', tipo: 'maquina', rotulo: 'Máquina' }],
    title: 'Abastecimentos da Frota',
    icon: Truck,
    desc: 'Lista de abastecimentos com responsável, leitura do medidor, litros e custo.',
    tags: ['Logística', 'Operacional'],
  },
  {
    ...FROTA,
    id: 'frota-rateio',
    title: 'Rateio do Uso das Máquinas',
    icon: Settings,
    desc: 'Custo de cada apontamento e o lote ou pasto que o recebeu.',
    tags: ['Operacional'],
  },
  {
    ...FROTA,
    id: 'frota-fretes',
    title: 'Fretes',
    icon: Truck,
    desc: 'Fretes próprios e de terceiros, custo por cabeça e valor cobrado.',
    tags: ['Operacional'],
  },
  {
    ...FROTA,
    id: 'frota-vencimentos',
    title: 'Vencimentos da Frota',
    icon: Settings,
    desc: 'Documentos das máquinas e CNH dos operadores, vencidos e a vencer.',
    tags: ['Operacional'],
  },
  {
    ...FROTA,
    id: 'frota-paradas',
    title: 'Máquinas Paradas',
    icon: Settings,
    desc: 'Horas paradas por ordem de serviço e paradas ainda em aberto.',
    tags: ['Operacional'],
  },
  {
    ...FROTA,
    id: 'frota-operadores',
    title: 'Consumo por Operador',
    icon: Truck,
    desc: 'Litros e custo de abastecimento por operador.',
    tags: ['Operacional'],
  },
  {
    ...SUPRIMENTOS,
    id: '13',
    filtros: [
      { id: 'searchTerm', tipo: 'busca', rotulo: 'Produto ou categoria' },
      {
        id: 'situacao',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: [
          { valor: 'saldo', rotulo: 'Com saldo' },
          { valor: 'abaixo', rotulo: 'Abaixo do mínimo' },
        ],
      },
    ],
    title: 'Posição de Estoque',
    icon: Package,
    desc: 'Insumos com saldo atual, estoque mínimo e custo.',
    tags: ['Logística', 'Operacional'],
  },
  {
    ...SUPRIMENTOS,
    id: '14',
    filtros: [
      { id: 'searchTerm', tipo: 'busca', rotulo: 'Número ou fornecedor' },
      {
        id: 'status',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: ['Aguardando entrega', 'Recebido em parte', 'Recebido', 'Cancelado'].map(igual),
      },
    ],
    title: 'Pedidos de Compra',
    icon: ShoppingCart,
    desc: 'Pedidos de compra com fornecedor, data, valor e situação.',
    tags: ['Operacional', 'Financeiro'],
  },
  {
    id: '16',
    filtros: [
      { id: 'searchTerm', tipo: 'busca', rotulo: 'Número, cliente ou produto' },
      {
        id: 'status',
        tipo: 'opcao',
        rotulo: 'Situação',
        opcoes: ['Em aberto', 'Entregue', 'Cancelado'].map(igual),
      },
    ],
    title: 'Pedidos de Venda',
    category: 'sales',
    icon: TrendingUp,
    desc: 'Pedidos de venda com cliente, data, valor e situação.',
    color: '#db2777',
    categoryLabel: 'COMERCIAL',
    tags: ['Financeiro'],
  },
  {
    id: 'vendas-por-comprador',
    title: 'Vendas de Gado por Comprador',
    category: 'sales',
    icon: TrendingUp,
    desc: 'Cabeças, arrobas, R$/@ médio, rendimento, Funrural e prazo por comprador, nos acertos do período.',
    color: '#db2777',
    categoryLabel: 'COMERCIAL',
    tags: ['Financeiro'],
  },
  {
    id: 'posicao-contratos',
    title: 'Posição de Contratos de Venda',
    category: 'sales',
    icon: TrendingUp,
    desc: 'Contratado, entregue, a entregar, fixado e a fixar de cada contrato vigente.',
    color: '#db2777',
    categoryLabel: 'COMERCIAL',
    tags: ['Financeiro'],
  },
  {
    id: 'funrural-periodo',
    title: 'Funrural Retido no Período',
    category: 'sales',
    icon: TrendingUp,
    desc: 'Por romaneio acertado: base, alíquota e valor retido, para conferência do contador.',
    color: '#db2777',
    categoryLabel: 'COMERCIAL',
    tags: ['Financeiro'],
  },
  {
    id: '18',
    filtros: [
      { id: 'search', tipo: 'busca', rotulo: 'Descrição ou brinco' },
      {
        id: 'action',
        tipo: 'opcao',
        rotulo: 'Ação',
        opcoes: [
          { valor: 'INSERT', rotulo: 'Inclusões' },
          { valor: 'UPDATE', rotulo: 'Alterações' },
          { valor: 'DELETE', rotulo: 'Exclusões' },
        ],
      },
    ],
    daEmpresa: true,
    title: 'Log de Auditoria',
    category: 'gov',
    icon: Shield,
    desc: 'Quem fez o quê no sistema e quando.',
    color: '#94a3b8',
    categoryLabel: 'GOVERNANÇA',
    tags: ['Auditoria'],
  },
];

/** Relatórios cujo handler aplica `dateStart`/`dateEnd`. Os demais mostram a posição de hoje e o visualizador avisa. */
export const RELATORIOS_COM_PERIODO = new Set([
  'inventario-categoria',
  'movimentacao-rebanho',
  'ganho-por-lote',
  'fechamento-confinamento',
  '6',
  '14',
  'evolucao-desfrute',
  'desmama',
  '1',
  'contas-pagar',
  'contas-receber',
  '4',
  '16',
  '18',
  '31',
  'extrato-por-conta',
  'razao-categoria',
  'vendas-por-comprador',
  'funrural-periodo',
  'fluxo-previsto-realizado',
  // FRO-17: ordens de serviço e abastecimentos respeitam o período escolhido.
  '29',
  '30',
  'frota-rateio',
  'frota-fretes',
  'frota-paradas',
  'frota-operadores',
]);

/** Relatórios de posição: valem em uma data, não em um intervalo. */
export const RELATORIOS_POR_DATA = new Set(['inventario-categoria']);

/** Relatórios que só fazem sentido com período: sem escolha na tela, abrem no mês atual. */
export const RELATORIOS_PERIODO_OBRIGATORIO = new Set([
  'extrato-por-conta',
  'razao-categoria',
  'vendas-por-comprador',
  'funrural-periodo',
  'fluxo-previsto-realizado',
]);

/** Etiquetas em uso no catálogo (o filtro só oferece o que existe). */
export const TAGS_RELATORIOS = [...new Set(CATALOGO_RELATORIOS.flatMap((r) => r.tags))].sort(
  (a, b) => a.localeCompare(b, 'pt-BR')
);

// Módulo(s) de permissão que dão leitura aos dados de cada categoria de relatório (o servidor aplica a
// mesma regra nas tabelas; aqui só se evita oferecer relatório que viria vazio).
const CATEGORIA_PARA_PERMISSAO: Record<CategoriaRelatorio, string[]> = {
  livestock: ['bovinocultura'],
  haras: ['haras'],
  finance: ['financeiro'],
  fleet: ['frota'],
  supply: ['logistica', 'compras'],
  sales: ['comercial'],
  gov: ['financeiro', 'admin'],
};

// Módulo do plano contratado. planoTemModulo aceita "Pecuária" e "Bovinocultura" como o mesmo módulo: com o nome
// comparado ao pé da letra, os planos que usam "Pecuária" não viam nenhum relatório do rebanho.
const CATEGORIA_PARA_PLANO: Record<CategoriaRelatorio, string[]> = {
  livestock: ['Bovinocultura'],
  haras: ['Haras'],
  finance: ['Financeiro & Banco'],
  fleet: ['Máquina & Frota'],
  supply: ['Compra & Cotação', 'Estoque'],
  sales: ['Venda & CRM'],
  gov: ['Financeiro & Banco', 'Administração'],
};

/** Relatórios que o perfil pode ler e o plano inclui. `modulosDoPlano` nulo ou vazio = plano sem restrição. */
export const relatoriosDisponiveis = (
  can: (modulo: string, acao: 'read') => boolean,
  modulosDoPlano: string[] | null,
  comHaras = false
): RelatorioCatalogo[] =>
  CATALOGO_RELATORIOS.filter(
    (r) =>
      CATEGORIA_PARA_PERMISSAO[r.category].some((m) => can(m, 'read')) &&
      (!r.permissao || can(r.permissao, 'read')) &&
      // o Haras é pago à parte: plano sem restrição também precisa contratar
      (r.category === 'haras'
        ? comHaras
        : !modulosDoPlano?.length ||
          CATEGORIA_PARA_PLANO[r.category].some((m) => planoTemModulo(modulosDoPlano, m)))
  );
