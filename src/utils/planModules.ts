/**
 * Compara o que o app procura (menu e guardas de rota) com a lista de módulos gravada em cada plano.
 * Os nomes divergiram ao longo do tempo e isso escondia telas de quem estava em plano com lista:
 *  - módulo renomeado: planos antigos têm "Pecuária"; os atuais, "Bovinocultura";
 *  - tela com nome diferente: o menu usa "Contas Bancária" e "Conciliações Bancária", os planos
 *    têm "Contas Bancárias" e "Conciliação Bancária";
 *  - tela nova que ainda não consta em nenhum plano (Adiantamentos, Configuração fiscal, Ofertas por
 *    praça, Compras & Entrada): acompanha o módulo-pai, em vez de ficar escondida de todos.
 */
const NOMES_ALTERNATIVOS_DO_MODULO: Record<string, string> = {
  Bovinocultura: 'Pecuária',
  Pecuária: 'Bovinocultura',
};

const NOMES_ALTERNATIVOS_DA_TELA: Record<string, string[]> = {
  'Financeiro & Banco:Contas Bancária': ['Financeiro & Banco:Contas Bancárias'],
  'Financeiro & Banco:Contas Bancárias': ['Financeiro & Banco:Contas Bancária'],
  'Financeiro & Banco:Conciliações Bancária': ['Financeiro & Banco:Conciliação Bancária'],
  'Financeiro & Banco:Conciliação Bancária': ['Financeiro & Banco:Conciliações Bancária'],
};

const TELAS_QUE_ACOMPANHAM_O_MODULO = new Set([
  'Administração:Configuração fiscal',
  'Mercado:Ofertas por praça',
  'Financeiro & Banco:Adiantamentos',
  'Bovinocultura:Compras & Entrada',
]);

const comAliasDeModulo = (nome: string): string | null => {
  const [modulo, ...resto] = nome.split(':');
  const alternativo = NOMES_ALTERNATIVOS_DO_MODULO[modulo];
  return alternativo ? [alternativo, ...resto].join(':') : null;
};

export const planoTemModulo = (modulosDoPlano: string[], nome: string): boolean => {
  if (modulosDoPlano.includes(nome)) {
    return true;
  }
  const viaModulo = comAliasDeModulo(nome);
  if (viaModulo && modulosDoPlano.includes(viaModulo)) {
    return true;
  }
  for (const alt of NOMES_ALTERNATIVOS_DA_TELA[nome] || []) {
    if (modulosDoPlano.includes(alt) || modulosDoPlano.includes(comAliasDeModulo(alt) || '')) {
      return true;
    }
  }
  if (TELAS_QUE_ACOMPANHAM_O_MODULO.has(nome)) {
    return planoTemModulo(modulosDoPlano, nome.split(':')[0]);
  }
  return false;
};
