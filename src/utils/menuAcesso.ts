import { planoTemModulo } from './planModules';
import { podeAprovarAlgo } from './alcadaAcesso';
import { telaForaDaEspecie } from '../constants/telasPorEspecie';
import { harasContratado } from './haras';

/** Telas do Rebanho que o Haras já tem: numa fazenda só de cavalos, não aparecem nos dois menus. */
const TELAS_NO_HARAS = ['/rebanho/animal', '/rebanho/sanidade', '/rebanho/reproducao'];

type PodeFn = (modulo: string, acao?: 'read' | 'write' | 'approve' | 'delete') => boolean;

interface TenantDoMenu {
  plano?: string | null;
  plan_details?: {
    modules?: unknown;
    modulos_adicionais?: unknown;
    settings?: { sem_restricao?: boolean } | null;
  } | null;
}

interface SubItemMenu {
  title: string;
  href: string;
  permission?: string;
  /** Basta uma destas permissões de leitura. */
  anyOf?: string[];
  /** Só para quem pode lançar. */
  escrita?: boolean;
  tambem?: string;
  /** "Módulo:Tela" no plano, quando difere de grupo + título. */
  plano?: string;
  /** Módulo pago à parte: exige o adicional e a permissão de lançar nele. */
  soContratado?: 'haras';
}

interface ItemMenu {
  title: string;
  href?: string;
  permission?: string;
  soAprovador?: boolean;
  /** Módulo pago à parte: não aparece nem em plano sem restrição. */
  soContratado?: boolean;
  plano?: string;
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

/** O plano da empresa inclui o módulo? Serve para não consultar o que ela não usa. */
export function planoInclui(tenant: TenantDoMenu | null | undefined, modulo: string): boolean {
  const modulos = tenant?.plan_details?.modules;
  return planoSemRestricao(tenant) || !Array.isArray(modulos) || planoTemModulo(modulos, modulo);
}

/** Itens do menu que o usuário vê: mesma regra da barra lateral (perfil + plano + criação aberta). */
export function filtrarMenuPorAcesso<T extends ItemMenu>(
  items: T[],
  ctx: { can: PodeFn; tenant: TenantDoMenu | null | undefined; especieId?: string | null }
): T[] {
  const { can, tenant, especieId } = ctx;
  const planModules = tenant?.plan_details?.modules;
  const restrito = !!tenant && !planoSemRestricao(tenant) && Array.isArray(planModules);
  const checkPermission = (p?: string, anyOf?: string[]) =>
    anyOf ? anyOf.some((x) => can(x, 'read')) : !p || can(p, 'read');
  const checkPlan = (nome: string) => !restrito || planoTemModulo(planModules as string[], nome);

  const comHaras = harasContratado(tenant);
  // A Central aparece dentro da Administração para quem configura a empresa (admin_config).
  const veCentralNaAdmin = checkPermission('admin_config');
  return items
    .filter((item) => {
      if (item.soAprovador) {
        // Quem entra na Administração já vê a Central lá dentro; aqui só o aprovador sem esse acesso.
        return !veCentralNaAdmin && podeAprovarAlgo(can);
      }
      if (item.soContratado && !comHaras) {
        return false;
      }
      // grupo de atalhos: cada linha confere o plano da própria tela
      const soAtalhos = !!item.subItems?.length && item.subItems.every((sub) => sub.plano);
      return checkPermission(item.permission) && (soAtalhos || checkPlan(item.plano ?? item.title));
    })
    .map((item) => {
      if (!item.subItems) {
        return item;
      }
      return {
        ...item,
        subItems: item.subItems.filter(
          (sub) =>
            !telaForaDaEspecie(sub.href, especieId) &&
            !(comHaras && especieId === 'equino' && TELAS_NO_HARAS.includes(sub.href)) &&
            checkPermission(sub.permission, sub.anyOf) &&
            checkPermission(sub.tambem) &&
            (!sub.escrita || can(sub.permission ?? '', 'write')) &&
            (!sub.soContratado || (comHaras && can(sub.soContratado, 'write'))) &&
            checkPlan(sub.plano ?? `${item.title}:${sub.title}`)
        ),
      };
    })
    .filter((item) => !item.subItems || item.subItems.length > 0 || item.href);
}

/**
 * Peão, vaqueiro, capataz: lança no curral e no estoque e não vê dinheiro nem cadastro da empresa.
 * Para essa pessoa o sistema abre direto no Modo Campo (UX-04).
 */
export function ehPerfilDeCampo(can: PodeFn): boolean {
  return (
    can('bovinocultura_animais', 'write') &&
    can('logistica', 'write') &&
    !['financeiro', 'compras', 'comercial', 'admin'].some((m) => can(m, 'read'))
  );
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
