/**
 * Compara o que o app procura (menu e guardas de rota) com a lista de módulos gravada em cada plano.
 * Os nomes divergiram ao longo do tempo e isso escondia telas de quem estava em plano com lista:
 *  - módulo renomeado: planos antigos têm "Pecuária"; os atuais, "Bovinocultura";
 *  - tela com nome diferente: o menu usa "Contas Bancária" e "Conciliações Bancária", os planos
 *    têm "Contas Bancárias" e "Conciliação Bancária";
 *  - tela nova que ainda não consta em nenhum plano (Adiantamentos, Configuração fiscal, Ofertas por
 *    praça, Compras & Entrada): acompanha o módulo-pai, em vez de ficar escondida de todos.
 */
import { SAAS_MODULES } from '../config/saasModules';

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

const comAliasDeModulo = (nome: string): string | null => {
  const [modulo, ...resto] = nome.split(':');
  const alternativo = NOMES_ALTERNATIVOS_DO_MODULO[modulo];
  return alternativo ? [alternativo, ...resto].join(':') : null;
};

const telasDoCatalogo = (): Set<string> =>
  new Set(SAAS_MODULES.flatMap((m) => m.submodules.map((sub) => sub.id)));

const variantesDoNome = (nome: string): string[] => {
  const base = [nome, ...(NOMES_ALTERNATIVOS_DA_TELA[nome] || [])];
  // o menu diz "Painel"; o catálogo e os planos gravados seguem com "Intelligence Hub"
  if (nome.endsWith(':Painel')) {
    base.push(nome.replace(/:Painel$/, ':Intelligence Hub'));
  }
  return base.flatMap((n) => [n, comAliasDeModulo(n)].filter((x): x is string => !!x));
};

export interface OpcoesPlanoModulo {
  /** Telas que o cadastro de planos conhece ("Módulo:Tela"). Padrão: SAAS_MODULES. */
  telasConhecidas?: Set<string>;
}

/**
 * Regra (UX-02): uma tela aparece quando o módulo-pai está no plano E (o plano não lista nenhuma tela
 * daquele módulo, OU lista esta tela, OU a tela nem existe no cadastro de planos — tela nova nunca
 * some de quem pagou o módulo). Nome sem ":" (módulo) é comparado direto.
 */
export const planoTemModulo = (
  modulosDoPlano: string[],
  nome: string,
  opcoes: OpcoesPlanoModulo = {}
): boolean => {
  const variantes = variantesDoNome(nome);
  if (variantes.some((v) => modulosDoPlano.includes(v))) {
    return true;
  }
  const [modulo, ...resto] = nome.split(':');
  if (resto.length === 0) {
    return false;
  }
  const modulos = [modulo, comAliasDeModulo(modulo)].filter((x): x is string => !!x);
  if (!modulos.some((m) => modulosDoPlano.includes(m))) {
    return false;
  }
  const listaTelas = modulosDoPlano.some((m) => modulos.some((mod) => m.startsWith(`${mod}:`)));
  if (!listaTelas) {
    return true;
  }
  const conhecidas = opcoes.telasConhecidas ?? telasDoCatalogo();
  return !variantes.some((v) => conhecidas.has(v));
};
