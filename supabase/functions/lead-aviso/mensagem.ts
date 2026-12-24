export interface Lead {
  id: string;
  name: string;
  email: string;
  phone: string | null;
  company_name: string | null;
  notes: string | null;
}

// o texto vem de um formulário público: nada entra no HTML sem escape
const esc = (t: string) =>
  t.replace(
    /[&<>"']/g,
    (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!
  );

export function montarEmail(l: Lead) {
  const linhas = [
    ['Nome', l.name],
    ['Celular', l.phone],
    ['E-mail', l.email],
    ['Fazenda ou empresa', l.company_name],
    ['Mensagem', l.notes],
  ].filter((x): x is [string, string] => !!x[1]);
  return {
    subject: `Novo contato pelo site: ${l.name.replace(/\s+/g, ' ')}`,
    reply_to: l.email,
    html: `${linhas
      .map(([r, v]) => `<p><strong>${r}:</strong> ${esc(v).replace(/\n/g, '<br>')}</p>`)
      .join('')}<p>O contato também está no painel SaaS, em Leads de Vendas.</p>`,
  };
}
