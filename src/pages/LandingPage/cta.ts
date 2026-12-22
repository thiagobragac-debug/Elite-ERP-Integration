/** LAN-20: a página tem um só CTA principal (teste) e um secundário (WhatsApp). */
export const CTA_TESTE = 'Teste grátis de 14 dias';

/** O texto do herói é editável no admin; o padrão antigo gravado vira o CTA único. */
export const textoCtaHeroi = (configurado?: string | null): string => {
  const t = configurado?.trim();
  return !t || t.toLowerCase() === 'teste gratuito' ? CTA_TESTE : t;
};
