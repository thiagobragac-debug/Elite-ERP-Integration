/** FRO-20: quem pode receber o push, pela mesma matriz de permissões do servidor. */
export function podeReceber(
  perfil: { role?: string | null; perfis_usuario?: unknown },
  tipoAlerta: string | null
): boolean {
  const papel = String(perfil.role ?? '').toUpperCase();
  if (['ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'].includes(papel)) {
    return true;
  }
  const vinculo = Array.isArray(perfil.perfis_usuario)
    ? perfil.perfis_usuario[0]
    : perfil.perfis_usuario;
  const perm = (vinculo as { permissoes?: unknown } | null | undefined)?.permissoes;
  const le = (modulo: string): boolean => {
    if (Array.isArray(perm)) {
      return perm.some((p) => ['all', modulo, `${modulo}_read`].includes(String(p).toLowerCase()));
    }
    if (perm && typeof perm === 'object') {
      const acoes = Object.entries(perm).find(([k]) => k.toLowerCase() === modulo)?.[1];
      return Array.isArray(acoes) && acoes.some((a) => String(a).toLowerCase() === 'read');
    }
    return false;
  };
  return le('mercado') && (tipoAlerta !== 'MARGEM_LOTE' || le('financeiro'));
}
