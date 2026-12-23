import { dreCompetencia } from './financeiroDre';
import type { ReportHandler } from '../../types/reports';
import * as bovinocultura from './bovinocultura';
import * as financeiro from './financeiro';
import * as logistica from './logistica';
import * as frota from './frota';
import * as governanca from './governanca';
import * as comercial from './comercial';
import { livestockOverview } from './livestockOverview';
import * as fechamento from './fechamento';
import * as zootecnico from './zootecnico';

export const handlers: Record<string, ReportHandler> = {
  // Bovinocultura
  'performance-ponderal': bovinocultura.performancePonderal,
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

  // Logística/Suprimentos
  'consumo-frotas': logistica.consumoFrotas,
  'manutencoes-frota': logistica.manutencoesFrota,
  'suprimentos-inventario': logistica.suprimentosInventario,
  'pedidos-compra': logistica.pedidosCompra,

  // Governança
  'admin-overview': governanca.adminOverview,
  'audit-logs': governanca.auditLogs,
  'perfis-usuario': governanca.perfisUsuario,

  // Comercial
  'pedidos-venda': comercial.pedidosVenda,
  clientes: comercial.clientes,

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
  '1': bovinocultura.performancePonderal,
  '2': bovinocultura.pastagens,
  '3': bovinocultura.animais,
  '4': bovinocultura.sanidadeAnimal,
  '5': bovinocultura.confinamento,
  '6': financeiro.fluxoCaixa,
  '10': logistica.tcoFrota,
  '11': logistica.eficienciaDiesel,
  '12': logistica.planoPreventivoFrota,
  '13': logistica.suprimentosInventario,
  '14': logistica.pedidosCompra,
  '16': comercial.pedidosVenda,
  '18': governanca.auditLogs,
  // listagens da Frota que os relatórios 10-12 deixaram de ser
  '29': logistica.manutencoesFrota,
  '30': logistica.consumoFrotas,
  'frota-rateio': frota.rateioFrota,
  'frota-fretes': frota.fretesFrota,
  'frota-vencimentos': frota.vencimentosFrota,
  'frota-paradas': frota.paradasFrota,
  'frota-operadores': frota.consumoPorOperador,
  '31': dreCompetencia,
  'evolucao-desfrute': zootecnico.evolucaoDesfrute,
  desmama: zootecnico.desmama,
  'carencia-vigente': zootecnico.carenciaVigente,
};
