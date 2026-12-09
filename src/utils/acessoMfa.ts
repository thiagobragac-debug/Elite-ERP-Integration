// Decide o que fazer com a verificação em duas etapas (MFA) a cada tela protegida.
//
// Antes (SAAS-13) todo ADMIN era levado ao cadastro do aplicativo no primeiro acesso, sem como pular
// e sem recuperação. Agora MFA é escolha do cliente:
//  - dono do SaaS (SAAS_ADMIN): sempre exige;
//  - quem já tem fator verificado: exige o código (aal2);
//  - ADMIN de organização que ligou "mfa_required" e ainda não tem fator: cadastro obrigatório;
//  - todos os demais passam direto.

export type NivelAal = 'aal1' | 'aal2' | null | undefined;

export type DecisaoMfa = 'liberar' | 'desafio' | 'cadastro';

export interface EntradaMfa {
  /** Papel no perfil (profiles.role) — não o `user_metadata`. */
  papel?: string | null;
  /** Nível atual da sessão. */
  nivelAtual: NivelAal;
  /** Nível que a conta exige pelo que tem cadastrado: 'aal2' quando há fator verificado. */
  proximoNivel: NivelAal;
  /** tenant_security_settings.mfa_required da organização ativa. */
  organizacaoExigeMfa?: boolean;
}

const ehAdmin = (papel?: string | null) =>
  ['ADMIN', 'ADMINISTRADOR'].includes(String(papel ?? '').toUpperCase());
const ehDonoSaas = (papel?: string | null) => String(papel ?? '').toUpperCase() === 'SAAS_ADMIN';

export const decidirMfa = ({
  papel,
  nivelAtual,
  proximoNivel,
  organizacaoExigeMfa,
}: EntradaMfa): DecisaoMfa => {
  const temFator = proximoNivel === 'aal2';
  if (nivelAtual === 'aal2') {
    return 'liberar';
  }
  if (temFator) {
    return 'desafio';
  }
  if (ehDonoSaas(papel) || (ehAdmin(papel) && organizacaoExigeMfa === true)) {
    return 'cadastro';
  }
  return 'liberar';
};

/** O cliente pode desligar o próprio MFA? Não quando a organização exige (ADMIN) nem para o dono do SaaS. */
export const podeDesativarMfa = (
  papel: string | null | undefined,
  organizacaoExigeMfa: boolean | undefined
): boolean => !ehDonoSaas(papel) && !(ehAdmin(papel) && organizacaoExigeMfa === true);
