/**
 * Versão dos Termos de Uso e da Política de Privacidade vigentes.
 * Mude esta data SEMPRE que os textos mudarem: ela é gravada no aceite do cadastro
 * (`user_metadata.terms_version`) e permite saber o que cada usuário aceitou.
 */
export const TERMS_VERSION = '2026-12-07';

/**
 * Canal do titular / encarregado (LGPD art. 41). Defina `VITE_PRIVACY_EMAIL` no ambiente.
 * Enquanto não definido, as páginas mostram um aviso em vez de um e-mail inventado.
 */
export const PRIVACY_CONTACT_EMAIL: string | null =
  (import.meta.env.VITE_PRIVACY_EMAIL as string | undefined)?.trim() || null;

/** Operadores/subprocessadores que tratam dados em nome do Tauze (conferir antes de publicar). */
export const SUBPROCESSADORES: { nome: string; finalidade: string; dados: string }[] = [
  {
    nome: 'Supabase',
    finalidade: 'Banco de dados, autenticação e funções do servidor',
    dados: 'Todos os dados da conta e da operação',
  },
  {
    nome: 'Sentry',
    finalidade: 'Monitoramento de erros e desempenho',
    dados: 'Dados técnicos de erro; textos da tela mascarados',
  },
  {
    nome: 'PostHog',
    finalidade: 'Análise de uso do produto (pode ser desativada no Perfil)',
    dados: 'Identificador do usuário e do tenant; sem e-mail',
  },
  {
    nome: 'Stripe, Asaas e Pagar.me',
    finalidade: 'Cobrança de assinaturas',
    dados: 'Nome, documento e dados de cobrança do assinante',
  },
];
