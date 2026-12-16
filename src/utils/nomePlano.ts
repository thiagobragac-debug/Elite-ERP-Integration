/** Nome do plano como o cliente lê: sem o prefixo "Plano" e com o teste grátis explícito (SAAS-24). */
export function nomeExibidoDoPlano(nome: string | null | undefined): string {
  const n = String(nome ?? '').trim();
  if (!n) {
    return 'Sem plano contratado';
  }
  if (/trial/i.test(n)) {
    return 'Teste grátis';
  }
  if (n === 'BETA_FREE') {
    return 'Acesso liberado';
  }
  return n.replace(/^plano\s+/i, '');
}
