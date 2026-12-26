import { dreCompetencia } from './financeiroDre';
import type { ReportHandler } from '../../types/reports';
import * as bovinocultura from './bovinocultura';
import * as financeiro from './financeiro';
import * as logistica from './logistica';
import * as frota from './frota';
import * as governanca from './governanca';
import * as listagens from './listagens';
import * as haras from './haras';
import * as rebanho from './relatoriosRebanho';
import { livestockOverview } from './livestockOverview';
import * as fechamento from './fechamento';
import * as zootecnico from './zootecnico';

export const handlers: Record<string, ReportHandler> = {
  // Bovinocultura
  'sanidade-animal': bovinocultura.sanidadeAnimal,
  pastagens: bovinocultura.pastagens,
  confinamento: bovinocultura.confinamento,
  reproducao: bovinocultura.reproducao,
  dietas: bovinocultura.dietas,
  animais: bovinocultura.animais,
  lotes: bovinocultura.lotes,
  pesagens: bovinocultura.pesagens,
  'livestock-overview': livestockOverview,

  // Financeiro - Diamond Precision 5.0
  'fluxo-caixa': financeiro.fluxoCaixa,
  'contas-pagar': financeiro.contasPagar,
  'contas-receber': financeiro.contasReceber,
  'extrato-bancario': financeiro.extratoBancario,
  'finance-overview': financeiro.financeOverview,

  // Governança
  'admin-overview': governanca.adminOverview,
  'audit-logs': governanca.auditLogs,

  // Fechamento do mês (REL-05): somas no servidor, período obrigatório
  'extrato-por-conta': fechamento.extratoPorConta,
  'razao-categoria': fechamento.razaoPorCategoria,
  'vendas-por-comprador': fechamento.vendasPorComprador,
  'funrural-periodo': fechamento.funruralPeriodo,
  inadimplencia: fechamento.inadimplencia,
  'fluxo-previsto-realizado': fechamento.fluxoPrevistoRealizado,
  'resultado-lote-vendido': fechamento.resultadoLoteVendido,
  'posicao-contratos': fechamento.posicaoContratos,
  'posicao-financiamentos': fechamento.posicaoFinanciamentos,

  // IDs numéricos do catálogo de relatórios (src/pages/Reports/catalogo.ts). Só o que abre o que o título promete:
  // os retirados (7, 8, 9, 15, 17, 19 a 28) apontavam para o relatório de outro assunto (REL-01).
  '1': rebanho.ganhoDePeso,
  '2': bovinocultura.pastagens,
  '3': bovinocultura.inventarioDoRebanho,
  '4': bovinocultura.sanidadeAnimal,
  '5': bovinocultura.confinamento,
  '6': financeiro.fluxoCaixa,
  '10': logistica.tcoFrota,
  '11': logistica.eficienciaDiesel,
  '12': logistica.planoPreventivoFrota,
  '13': listagens.posicaoEstoque,
  '14': listagens.pedidosCompra,
  '16': listagens.pedidosVenda,
  '18': governanca.auditLogs,
  // listagens da Frota que os relatórios 10-12 deixaram de ser
  '29': listagens.ordensDeServico,
  '30': listagens.abastecimentosFrota,
  'frota-rateio': frota.rateioFrota,
  'frota-fretes': frota.fretesFrota,
  'frota-vencimentos': frota.vencimentosFrota,
  'frota-paradas': frota.paradasFrota,
  'frota-operadores': frota.consumoPorOperador,
  '31': dreCompetencia,
  'evolucao-desfrute': rebanho.evolucaoDesfrute,
  desmama: zootecnico.desmama,
  'carencia-vigente': zootecnico.carenciaVigente,

  // Para entregar fora da fazenda: banco, contador, defesa sanitária e sócio (REL-05)
  'inventario-categoria': rebanho.inventarioPorCategoria,
  'movimentacao-rebanho': rebanho.movimentacaoRebanho,
  'ganho-por-lote': rebanho.ganhoPorLote,
  'fechamento-confinamento': rebanho.fechamentoConfinamento,

  // Haras: só para quem contratou o módulo
  'haras-estacao': haras.estacaoDoHaras,
  'haras-plantel': haras.plantelDoHaras,
  'haras-pendencias': haras.pendenciasDoHaras,
};

/** Telas e relatórios do Rebanho que mostram uma criação por vez. Pastos fica de fora: um pasto recebe todas. */
export const SEGUEM_CRIACAO = new Set([
  'sanidade-animal',
  'confinamento',
  'reproducao',
  'dietas',
  'animais',
  'lotes',
  'pesagens',
  'livestock-overview',
  '1',
  '3',
  '4',
  '5',
  'inventario-categoria',
  'movimentacao-rebanho',
  'ganho-por-lote',
  'fechamento-confinamento',
  'evolucao-desfrute',
  'desmama',
  'carencia-vigente',
]);

/**
 * Relatórios que já leem o conjunto inteiro para somar. O visualizador pede tudo de uma vez e pagina na tela, e a
 * exportação não relê a cada mil linhas; têm também mais tempo para responder.
 */
export const LEEM_TUDO = new Set([
  '1',
  '13',
  '14',
  '16',
  '29',
  '30',
  'inventario-categoria',
  'movimentacao-rebanho',
  'ganho-por-lote',
  'fechamento-confinamento',
  'evolucao-desfrute',
  'desmama',
  'carencia-vigente',
  'extrato-por-conta',
  'razao-categoria',
  'vendas-por-comprador',
  'funrural-periodo',
  'inadimplencia',
  'fluxo-previsto-realizado',
  'resultado-lote-vendido',
  'posicao-contratos',
  'posicao-financiamentos',
  'frota-rateio',
  'frota-fretes',
  'frota-vencimentos',
  'frota-paradas',
  'frota-operadores',
  'haras-estacao',
  'haras-plantel',
  'haras-pendencias',
]);
