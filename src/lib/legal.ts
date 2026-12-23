/**
 * Versão dos Termos de Uso e da Política de Privacidade vigentes.
 * Mude esta data SEMPRE que os textos mudarem: ela é gravada no aceite do cadastro
 * (`user_metadata.terms_version`) e permite saber o que cada usuário aceitou.
 */
export const TERMS_VERSION = '2026-12-23';

/**
 * Canal do titular / encarregado (LGPD art. 41). Defina `VITE_PRIVACY_EMAIL` no ambiente.
 * Sem a variável, vale o contato já publicado no site.
 */
export const PRIVACY_CONTACT_EMAIL: string =
  (import.meta.env.VITE_PRIVACY_EMAIL as string | undefined)?.trim() || 'contato@tauze.com.br';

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
    nome: 'Google (Analytics)',
    finalidade: 'Medição de visitas do site público, só com o seu aceite',
    dados: 'Páginas visitadas, dados do navegador e identificador de cookie',
  },
  {
    nome: 'Meta (Pixel)',
    finalidade: 'Medição de anúncios no site público, só com o seu aceite',
    dados: 'Páginas visitadas, dados do navegador e identificador de cookie',
  },
  {
    nome: 'Fornecedor do chat do site (quando ativo)',
    finalidade: 'Atendimento no site público, só com o seu aceite',
    dados: 'Mensagens enviadas e dados do navegador',
  },
  {
    nome: 'Resend',
    finalidade: 'Envio dos e-mails do sistema e do aviso de contato pelo site',
    dados: 'Nome, e-mail e conteúdo do aviso',
  },
  {
    nome: 'Stripe, Asaas e Pagar.me',
    finalidade: 'Cobrança de assinaturas',
    dados: 'Nome, documento e dados de cobrança do assinante',
  },
];
