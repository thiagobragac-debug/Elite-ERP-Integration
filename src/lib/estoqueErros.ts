import { SERVIDOR_DEMOROU, TEMPO_ESGOTADO } from './tempoEsgotado';
import { numerosEmPortugues } from '../utils/numerosEmPortugues';

/** Traduz as mensagens técnicas do razão de estoque para algo que o usuário entenda. */
export function traduzErroEstoque(mensagem?: string): string {
  const m = mensagem || 'Erro desconhecido';
  if (TEMPO_ESGOTADO.test(m)) {
    return SERVIDOR_DEMOROU;
  }
  const regraNova = /(?:AUTORECEBIMENTO|ENTRADA_ACIMA_DO_LIMITE|ENTRADA_PAGA): (.*)$/s.exec(m);
  if (regraNova) {
    return regraNova[1].trim();
  }
  const saldo =
    /NEGATIVE_STOCK_PREVENTION:.*?Saldo atual: ([\d.,-]+).*?Quantidade solicitada: ([\d.,-]+)/.exec(
      m
    );
  if (saldo) {
    // O banco devolve numeric cru ("2198.0000000000000000"); a tela mostra 2.198.
    const limpa = (v: string) => {
      const n = Number(v.replace(/[.,]+$/, ''));
      return Number.isFinite(n)
        ? n.toLocaleString('pt-BR', { maximumFractionDigits: 3 })
        : v.replace(/[.,]+$/, '');
    };
    return `estoque insuficiente neste depósito (saldo ${limpa(saldo[1])}, solicitado ${limpa(saldo[2])}).`;
  }
  if (m.includes('NEGATIVE_STOCK_PREVENTION')) {
    return 'estoque insuficiente neste depósito.';
  }
  const regra = /REGRA_DEPOSITO_(?:CATEGORIA|CAPACIDADE): (.*)$/s.exec(m);
  if (regra) {
    return regra[1].trim();
  }
  const vencido = /(?:LOTE_VENCIDO|VALIDADE_VENCIDA): (.*)$/s.exec(m);
  if (vencido) {
    return vencido[1].trim();
  }
  const saldoLote = /SALDO_LOTE: (.*)$/s.exec(m);
  if (saldoLote) {
    return saldoLote[1].trim();
  }
  const custoObrigatorio = /CUSTO_OBRIGATORIO: (.*)$/s.exec(m);
  if (custoObrigatorio) {
    return custoObrigatorio[1].trim();
  }
  const peloDocumento = /ESTORNO_PELO_DOCUMENTO: (.*)$/s.exec(m);
  if (peloDocumento) {
    return peloDocumento[1].trim();
  }
  const emContagem = /DEPOSITO_EM_CONTAGEM: (.*)$/s.exec(m);
  if (emContagem) {
    return emContagem[1].trim();
  }
  // EST-29: estoque de terceiros. O servidor já devolve a frase pronta, depois do código.
  const terceiros =
    /(?:PROPRIETARIO_OBRIGATORIO|DEPOSITO_COM_MOVIMENTO|REMESSA_OBRIGATORIA|TRANSFERENCIA_TERCEIROS): (.*)$/s.exec(
      m
    );
  if (terceiros) {
    return terceiros[1].trim();
  }
  const retro = /SALDO_RETROATIVO: (.*)$/s.exec(m);
  if (retro) {
    return numerosEmPortugues(retro[1].trim());
  }
  const comSaldo = /DEPOSITO_COM_SALDO: (.*)$/s.exec(m);
  if (comSaldo) {
    return comSaldo[1].trim();
  }
  const loteObrigatorio = /LOTE_OBRIGATORIO: (.*)$/s.exec(m);
  if (loteObrigatorio) {
    return loteObrigatorio[1].trim();
  }
  if (m.includes('MOTIVO_OBRIGATORIO')) {
    return 'informe o motivo da divergência de cada item que será ajustado.';
  }
  const segunda = /SEGUNDA_CONTAGEM: (.*)$/s.exec(m);
  if (segunda) {
    return segunda[1].trim();
  }
  if (m.includes('AUTOAPROVACAO')) {
    return 'quem fez a contagem não pode aprovar o próprio inventário. Peça a outro aprovador.';
  }
  if (m.includes('INVENTARIO_AGUARDANDO')) {
    return 'esta contagem já foi enviada e aguarda aprovação.';
  }
  if (m.includes('INVENTARIO_VAZIO')) {
    return 'nenhum item foi contado: o inventário não pode ser concluído vazio.';
  }
  if (m.includes('DEPOSITO_OBRIGATORIO')) {
    return 'informe o depósito da movimentação.';
  }
  if (m.includes('DATA_FUTURA')) {
    return 'a data do lançamento está no futuro. Use hoje ou o dia em que aconteceu.';
  }
  if (m.includes('TIPO_INVALIDO')) {
    return 'tipo de movimentação inválido.';
  }
  const periodo = /(?:PERIOD_CLOSED|AUTO_LOCKED): (.*?\.)(?: Reabra|$)/s.exec(m);
  if (periodo) {
    return `${periodo[1].trim()} Para lançar ou alterar, é preciso reabrir o período em Administração (no campo, peça ao escritório).`;
  }
  if (m.includes('ux_produtos_nome_tenant')) {
    return 'já existe um item com esse nome.';
  }
  if (m.includes('ux_produtos_ean_tenant')) {
    return 'já existe um item com esse código de barras.';
  }
  if (m.includes('ux_produtos_codigo_tenant')) {
    return 'já existe um item com esse código interno.';
  }
  if (m.includes('DATA_RETROATIVA')) {
    return (
      /DATA_RETROATIVA: (.*)$/s.exec(m)?.[1].trim() ??
      'lançamento retroativo precisa de um aprovador.'
    );
  }
  if (m.includes('TRANSFERENCIA_COM_RECEBIMENTO')) {
    return 'transferência entre fazendas segue em trânsito: o destino precisa conferir e receber.';
  }
  if (m.includes('TRANSFERENCIA_EM_TRANSITO')) {
    return 'a carga ainda está em trânsito. Abra a aba Transferências e use Cancelar: o estoque volta à origem.';
  }
  if (m.includes('TRANSFERENCIA_JA_DEVOLVIDA')) {
    return 'esta transferência já foi desfeita e o estoque já voltou à origem.';
  }
  if (m.includes('TRANSFERENCIA_JA_FECHADA')) {
    return 'esta transferência já foi recebida, cancelada ou estornada.';
  }
  if (m.includes('QUANTIDADE_RECEBIDA_INVALIDA')) {
    return 'a quantidade recebida não pode ser maior que a enviada.';
  }
  if (m.includes('JUSTIFICATIVA_OBRIGATORIA')) {
    return 'perda e vencimento exigem justificativa (mínimo de 10 caracteres).';
  }
  if (m.includes('REQUISICAO_FECHADA')) {
    return 'esta requisição já foi atendida ou recusada.';
  }
  if (m.includes('DEPOSITO_COM_HISTORICO')) {
    return 'o depósito já tem movimentações e não pode mudar de fazenda. Crie outro depósito na fazenda de destino e transfira o saldo.';
  }
  if (m.includes('TITULO_COM_ADIANTAMENTO') || m.includes('NOTA_COM_COMPENSACAO')) {
    return 'há adiantamento compensado neste título. Estorne a compensação em Financeiro > Adiantamentos antes de excluir ou cancelar.';
  }
  // Demais regras do servidor: "CODIGO_DA_REGRA: mensagem" -> só a mensagem.
  const regraGenerica = /^(?:[A-Z]+_)+[A-Z]+: (.*)$/s.exec(m);
  if (regraGenerica) {
    return regraGenerica[1].trim();
  }
  return m;
}
