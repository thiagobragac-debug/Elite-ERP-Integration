/**
 * Os 4 cartões de cada tela alimentada por relatório (docs/padrao-indicadores.md).
 * O cartão nunca some: sem dados, ou com a consulta falhando, ele fica no lugar com "---".
 * Os rótulos são os mesmos do handler; a trava padraoIndicadores confere.
 */
export interface CartaoDaTela {
  /** Usado pelas telas que escolhem o ícone pelo id. */
  id?: string;
  label: string;
  /**
   * Histórico das barras: 'área.indicador' de `indicadores_historico`. Sem ele, o lugar das barras fica apagado:
   * use só quando o passado do número não foi guardado e não dá para reconstruir.
   */
  historico?: string;
}

const c = (label: string, historico?: string, id?: string): CartaoDaTela => ({
  ...(id ? { id } : {}),
  label,
  ...(historico ? { historico } : {}),
});

export const CARTOES_DA_TELA: Record<string, CartaoDaTela[]> = {
  animais: [
    c('Total Rebanho', 'rebanho.cabecas'),
    c('Peso Médio', 'rebanho.peso_medio'),
    c('Saídas do Rebanho', 'rebanho.saidas'),
    c('GMD Médio', 'rebanho.gmd'),
  ],
  lotes: [
    c('Lotes Operacionais', 'lotes.lotes'),
    c('Taxa de Ocupação', 'lotes.ocupacao'),
    c('Animais Totais', 'lotes.animais'),
    c('Uniformidade Lotes', 'lotes.uniformidade'),
  ],
  pastagens: [
    c('Área Total Pasto', 'pastos.area'),
    c('Média Lotação', 'pastos.lotacao'),
    c('Pastos em Descanso'),
    c('Capacidade Suporte', 'pastos.capacidade'),
  ],
  pesagens: [
    c('Total de Pesagens', 'rebanho.pesagens'),
    c('GMD Médio do rebanho', 'rebanho.gmd'),
    c('Peso Total Rebanho', 'rebanho.peso_total'),
    c('Peso Médio por Animal', 'rebanho.peso_medio_pesados'),
  ],
  reproducao: [
    c('Taxa de Prenhez', 'reproducao.prenhez'),
    c('Partos Previstos (30d)', 'reproducao.partos_previstos'),
    c('Total Prenhas', 'reproducao.prenhas'),
    c('Intervalo Entre Partos', 'reproducao.intervalo'),
  ],
  dietas: [
    c('Diária média (R$/cab/dia)', 'nutricao.diaria'),
    c('Conversão Alimentar (CA)', 'nutricao.conversao'),
    c('Consumo de MS (dieta total)', 'nutricao.consumo_ms'),
    c('Suplemento a Pasto', 'nutricao.suplemento'),
  ],
  'sanidade-animal': [
    c('Cobertura Sanitária', 'sanidade.cobertura'),
    c('Aplicações (Mês)', 'sanidade.aplicacoes'),
    c('Custo Sanitário / UA', 'sanidade.custo_ua'),
    c('Em Carência Ativa', 'sanidade.carencia'),
  ],
  confinamento: [
    c('Animais Confinados', 'confinamento.animais'),
    c('GMD dos confinados', 'confinamento.gmd'),
    c('Diária (R$/cab/dia)', 'confinamento.diaria'),
    c('Currais Ativos', 'confinamento.currais'),
  ],
  'livestock-overview': [
    c('Rebanho (cabeças)', 'rebanho.cabecas'),
    c('GMD Médio (Rebanho)', 'rebanho.gmd'),
    c('Taxa de Lotação', 'pastos.lotacao'),
    c('Animais em Carência', 'sanidade.carencia'),
  ],
  'contas-pagar': [
    c('A pagar (em aberto)', 'titulos.pagar_aberto'),
    c('Vencido', 'titulos.pagar_vencido'),
    c('A vencer em 30 dias', 'titulos.pagar_em_30'),
    c('Pago no mês', 'titulos.pagar_baixado'),
  ],
  'contas-receber': [
    c('A receber (em aberto)', 'titulos.receber_aberto'),
    c('Em atraso', 'titulos.receber_vencido'),
    c('A vencer em 30 dias', 'titulos.receber_em_30'),
    c('Recebido no mês', 'titulos.receber_baixado'),
  ],
  'fluxo-caixa': [
    c('Saldo em contas', 'caixa.saldo', 'patrimonio'),
    c('Resultado do mês (caixa)', 'caixa.resultado_mes', 'resultado'),
    c('Fôlego de caixa', 'caixa.folego', 'runway'),
    c('CPV dos animais vendidos', 'caixa.cpv', 'cpv'),
  ],
  'finance-overview': [
    c('Saldo em contas', 'caixa.saldo', 'patrimonio'),
    c('Resultado de Caixa (90 dias)', 'caixa.resultado_90', 'ebitda'),
    c('Quanto tempo o caixa aguenta', 'caixa.autonomia', 'runway'),
    c('Folga para pagar as contas', 'caixa.folga', 'liquidez'),
  ],
  'audit-logs': [
    c('Registros', 'admin.registros'),
    c('Inclusões', 'admin.inclusoes'),
    c('Alterações', 'admin.alteracoes'),
    c('Exclusões', 'admin.exclusoes'),
  ],
  'admin-overview': [
    c('Aprovações pendentes', 'admin.aprovacoes', 'pendencias'),
    c('Usuários ativos', 'admin.usuarios', 'licencas'),
    c('Sem acesso há 60 dias', undefined, 'alertas'),
    c('Usuários com 2FA', undefined, 'saude'),
  ],
};
