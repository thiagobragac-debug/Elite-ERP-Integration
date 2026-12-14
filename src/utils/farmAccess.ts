import { isAdminRole } from '../types/tenant';

/** Parte do perfil de que a regra de "Visão Global" precisa (aceita o UserProfile inteiro). */
export interface PerfilParaVisaoGlobal {
  role?: string | null;
  perfis_usuario?: { permissoes?: unknown } | null;
  permissoes?: unknown;
  fazendas_permitidas?: string[] | null;
}

/**
 * Quem pode ver todas as fazendas juntas ("Visão Global").
 * - Administrador (e SAAS_ADMIN): sempre.
 * - Perfil no formato novo (objeto): `permissoes.global_view = ['read']`.
 * - Perfil no formato antigo (lista): contém 'global_view' ou 'all'.
 * `permissoes` pode ser objeto, lista, texto JSON ou nada — nunca lança erro (UX-01).
 */
export function podeVisaoGlobal(perfil: PerfilParaVisaoGlobal | null | undefined): boolean {
  if (!perfil) {
    return false;
  }
  if (isAdminRole(perfil.role)) {
    return true;
  }
  // Usuário restrito a fazendas: o servidor só atende uma fazenda por vez, então não há Visão Global.
  if (Array.isArray(perfil.fazendas_permitidas) && perfil.fazendas_permitidas.length > 0) {
    return false;
  }
  let p: unknown = perfil.permissoes ?? perfil.perfis_usuario?.permissoes ?? null;
  if (typeof p === 'string') {
    try {
      p = JSON.parse(p);
    } catch {
      return false;
    }
  }
  if (Array.isArray(p)) {
    return p.some((x) => x === 'global_view' || x === 'all');
  }
  if (p && typeof p === 'object') {
    const gv = (p as Record<string, unknown>).global_view;
    return Array.isArray(gv) && gv.includes('read');
  }
  return false;
}
