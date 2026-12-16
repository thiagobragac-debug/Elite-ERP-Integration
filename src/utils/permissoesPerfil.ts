/**
 * Perfis de acesso guardam `permissoes` em dois formatos:
 *  - atual (ProfileForm): objeto { modulo: ['read','write',...] }
 *  - legado: array de strings (ex.: ['all'] ou ['financeiro'])
 * As telas de listagem/exportação precisam lidar com os dois sem quebrar.
 */

export const MODULOS_PERMISSAO_TOTAL = 8;

const parsePermissoes = (permissoes: unknown): unknown => {
  if (typeof permissoes === 'string') {
    try {
      return JSON.parse(permissoes);
    } catch {
      return permissoes.split(',').map((s) => s.trim());
    }
  }
  return permissoes;
};

/** Lista de módulos liberados (qualquer ação), na ordem em que foram gravados. */
export const modulosDoPerfil = (permissoes: unknown): string[] => {
  const p = parsePermissoes(permissoes);
  if (Array.isArray(p)) {
    return p.filter((x): x is string => typeof x === 'string' && x.length > 0);
  }
  if (p && typeof p === 'object') {
    return Object.entries(p as Record<string, unknown>)
      .filter(([, acoes]) => Array.isArray(acoes) && acoes.length > 0)
      .map(([modulo]) => modulo);
  }
  return [];
};

/** Perfil com acesso total: legado 'all' ou todos os módulos com todas as ações de exclusão. */
export const perfilTemAcessoTotal = (permissoes: unknown): boolean => {
  const p = parsePermissoes(permissoes);
  if (Array.isArray(p)) {
    return p.some((x) => typeof x === 'string' && x.toLowerCase() === 'all');
  }
  if (p && typeof p === 'object') {
    const entradas = Object.entries(p as Record<string, unknown>);
    // Assinatura e auditoria não têm ação de excluir (ADM-11): leitura e gravação bastam.
    const semExcluir = (chave: string) => chave === 'admin_billing' || chave === 'admin_audit';
    return (
      entradas.length >= MODULOS_PERMISSAO_TOTAL &&
      entradas.every(
        ([chave, acoes]) =>
          Array.isArray(acoes) &&
          acoes.includes('read') &&
          (acoes.includes('delete') || (semExcluir(chave) && acoes.length > 0))
      )
    );
  }
  return false;
};

/** Texto curto para exportação (CSV/Excel/PDF). */
export const resumoPermissoes = (permissoes: unknown): string =>
  perfilTemAcessoTotal(permissoes) ? 'Acesso total' : modulosDoPerfil(permissoes).join(', ');
