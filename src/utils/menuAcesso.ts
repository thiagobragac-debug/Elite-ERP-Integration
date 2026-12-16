import { planoTemModulo } from './planModules';
import { podeAprovarAlgo } from './alcadaAcesso';

type PodeFn = (modulo: string, acao?: 'read' | 'write' | 'approve' | 'delete') => boolean;

interface TenantDoMenu {
  plano?: string | null;
  plan_details?: { modules?: unknown; settings?: { sem_restricao?: boolean } | null } | null;
}

export interface SubItemMenu {
  title: string;
  href: string;
  permission?: string;
  /** Basta uma destas permissões de leitura. */
  anyOf?: string[];
}

export interface ItemMenu {
  title: string;
  href?: string;
  permission?: string;
  soAprovador?: boolean;
  subItems?: SubItemMenu[];
}

/**
 * Plano sem restrição de módulos: o interruptor vive no plano (`saas_plans.settings.sem_restricao`),
 * não num nome mágico. O nome BETA_FREE continua valendo até o plano ganhar o interruptor (SAAS-16).
 */
export function planoSemRestricao(tenant: TenantDoMenu | null | undefined): boolean {
  if (!tenant) {
    return true;
  }
  return tenant.plano === 'BETA_FREE' || tenant.plan_details?.settings?.sem_restricao === true;
}

/** Itens do menu que o usuário vê: mesma regra da barra lateral (perfil + plano). */
export function filtrarMenuPorAcesso<T extends ItemMenu>(
  items: T[],
  ctx: { can: PodeFn; tenant: TenantDoMenu | null | undefined; auditEnabled?: unknown }
): T[] {
  const { can, tenant, auditEnabled = true } = ctx;
  const planModules = tenant?.plan_details?.modules;
  const restrito = !!tenant && !planoSemRestricao(tenant) && Array.isArray(planModules);
  const checkPermission = (p?: string, anyOf?: string[]) =>
    anyOf ? anyOf.some((x) => can(x, 'read')) : !p || can(p, 'read');
  const checkPlan = (modulo: string, sub?: string) =>
    !restrito || planoTemModulo(planModules as string[], sub ? `${modulo}:${sub}` : modulo);

  // A Central aparece dentro da Administração para quem configura a empresa (admin_config).
  const veCentralNaAdmin = checkPermission('admin_config');
  return items
    .filter((item) => {
      if (item.soAprovador) {
        // Quem entra na Administração já vê a Central lá dentro; aqui só o aprovador sem esse acesso.
        return !veCentralNaAdmin && podeAprovarAlgo(can);
      }
      return checkPermission(item.permission) && checkPlan(item.title);
    })
    .map((item) => {
      if (!item.subItems) {
        return item;
      }
      return {
        ...item,
        subItems: item.subItems.filter((sub) => {
          if (!checkPermission(sub.permission, sub.anyOf) || !checkPlan(item.title, sub.title)) {
            return false;
          }
          return !(sub.title === 'Logs de Auditoria' && auditEnabled === false);
        }),
      };
    })
    .filter((item) => !item.subItems || item.subItems.length > 0 || item.href);
}

/** Todos os destinos (href) de uma lista de itens, incluindo subitens. */
export function hrefsDoMenu(items: ItemMenu[]): Set<string> {
  const set = new Set<string>();
  for (const it of items) {
    if (it.href) {
      set.add(it.href);
    }
    for (const sub of it.subItems ?? []) {
      set.add(sub.href);
    }
  }
  return set;
}
