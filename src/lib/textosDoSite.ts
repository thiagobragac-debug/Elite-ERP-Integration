/** Textos de fábrica antigos, ainda gravados na configuração: valem como "não configurado". */
const TEXTOS_ANTIGOS = [
  'Tecnologia de Precisão que Transforma sua Produção',
  'O ERP rural completo para gestão de rebanho, frota, financeiro e estoque em uma única plataforma integrada.',
  'Bem-vindo de volta à sua operação.',
  'Acompanhe rebanho, pastos, estoque, máquinas e financeiro em um só painel.',
];

/** O que o dono escreveu no painel, ou vazio. */
export const textoConfigurado = (texto: string | null | undefined): string => {
  const t = texto?.trim() ?? '';
  return TEXTOS_ANTIGOS.includes(t) ? '' : t;
};
