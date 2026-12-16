// ADM-09: resposta de fazenda_pode_excluir / unidade_pode_excluir: { tabela_ou_rotulo: quantidade }.
export type DependentesExclusao = Record<string, number>;

const ROTULOS: Record<string, [string, string]> = {
  animais: ['animal', 'animais'],
  lotes: ['lote', 'lotes'],
  pastos: ['pasto', 'pastos'],
  contas_pagar: ['conta a pagar', 'contas a pagar'],
  contas_receber: ['conta a receber', 'contas a receber'],
  movimentacoes_estoque: ['movimentação de estoque', 'movimentações de estoque'],
  contas_bancarias: ['conta bancária', 'contas bancárias'],
  depositos: ['depósito', 'depósitos'],
  certificados_digitais: ['certificado digital', 'certificados digitais'],
  romaneios: ['romaneio', 'romaneios'],
  fazendas: ['fazenda', 'fazendas'],
  maquinas: ['máquina', 'máquinas'],
  pesagens: ['pesagem', 'pesagens'],
  sanidade: ['manejo sanitário', 'manejos sanitários'],
  produtos: ['produto', 'produtos'],
  lcdpr_lancamentos: ['lançamento do LCDPR', 'lançamentos do LCDPR'],
};

/** "320 animais, 4 pastos e 2 contas bancárias" — ou null quando não há nada ligado. */
export function resumirDependentes(dep: DependentesExclusao | null | undefined): string | null {
  const itens = Object.entries(dep ?? {})
    .filter(([, n]) => Number(n) > 0)
    .sort((a, b) => Number(b[1]) - Number(a[1]));
  if (itens.length === 0) {
    return null;
  }
  const partes = itens.map(([tabela, n]) => {
    const [um, varios] = ROTULOS[tabela] ?? [tabela.replace(/_/g, ' '), tabela.replace(/_/g, ' ')];
    return `${n} ${Number(n) === 1 ? um : varios}`;
  });
  return partes.length === 1
    ? partes[0]
    : `${partes.slice(0, -1).join(', ')} e ${partes[partes.length - 1]}`;
}
