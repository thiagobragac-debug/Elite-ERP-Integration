import { useCallback } from 'react';
import { useTenantFarm, useTenantProfile } from '../contexts/TenantContext';
import type { Farm } from '../types/tenant';
import { podeVisaoGlobal } from '../utils/farmAccess';
import { isValidUUID } from '../utils/validation';
import { useCriacao } from './useCriacao';

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type SupabaseQuery = any;

interface FarmFilterReturn {
  applyFarmFilter: (query: SupabaseQuery) => SupabaseQuery;
  applyTenantFilter: (query: SupabaseQuery) => SupabaseQuery;
  isGlobalMode: boolean;
  activeFarmId: string | null;
  activeTenantId: string | null;
  activeFarm: Farm | null;
  /** Criação aberta no seletor do Rebanho; null quando a fazenda só tem gado. */
  especieId: string | null;
  /** Criações da fazenda aberta; em "Todas as fazendas", as de todas elas. */
  especies: string[];
  farms: Array<{ id: string }>;
  canCreate: boolean;
  insertPayload: {
    fazenda_id: string | null;
    tenant_id: string | null;
  };
}

/**
 * useFarmFilter — Tauze ERP v5.0 query helper
 *
 * Applies the correct Supabase filter depending on whether
 * the user is in "Visão Global" (all farms) or single-farm mode.
 *
 * Usage:
 *   const { applyFarmFilter, applyTenantFilter, isGlobalMode, activeFarmId, activeTenantId } = useFarmFilter();
 *   const query = applyFarmFilter(supabase.from('animais').select('*').eq('tenant_id', activeTenantId));
 */
export const useFarmFilter = (): FarmFilterReturn => {
  const { isGlobalMode, activeFarmId, activeTenantId, activeFarm, farms } = useTenantFarm();
  const { userProfile } = useTenantProfile();
  const { especieId, especies } = useCriacao();

  // UX-01: `permissoes` pode ser lista (formato antigo) ou objeto (formato atual); nunca lança erro.
  const veTodas = podeVisaoGlobal(userProfile);

  /**
   * For tables that have fazenda_id:
   *   Global → filter by tenant_id
   *   Specific → filter by fazenda_id
   * Mesma função entre desenhos da tela: quem a usa num efeito entraria em laço, buscando sem parar.
   */
  const applyFarmFilter = useCallback(
    (query: SupabaseQuery): SupabaseQuery => {
      // Debug logging for troubleshooting UUID issues
      if (import.meta.env.DEV) {
        if (activeFarmId && !isValidUUID(activeFarmId)) {
          console.warn(
            `[useFarmFilter] Invalid activeFarmId detected: "${activeFarmId}". Query might fail.`,
            {
              isGlobalMode,
              activeFarm,
            }
          );
        }
      }

      // MANDATORY SECURITY: Always filter by tenant_id first
      let safeQuery = query;
      if (activeTenantId && isValidUUID(activeTenantId)) {
        safeQuery = safeQuery.eq('tenant_id', activeTenantId);
      } else {
        safeQuery = safeQuery.is('tenant_id', null);
      }

      if (isGlobalMode) {
        if (veTodas) {
          return safeQuery;
        }
        const farmIds = farms.map((f) => f.id);
        if (farmIds.length === 0) {
          return safeQuery.is('fazenda_id', null);
        }
        return safeQuery.in('fazenda_id', farmIds);
      }

      if (!activeFarmId) {
        return safeQuery.is('fazenda_id', null);
      } // Silent during load
      if (!isValidUUID(activeFarmId)) {
        console.error('[useFarmFilter] Invalid activeFarmId format', { activeFarmId });
        return safeQuery.is('fazenda_id', null);
      }

      return safeQuery.eq('fazenda_id', activeFarmId);
    },
    [activeTenantId, activeFarmId, activeFarm, farms, isGlobalMode, veTodas]
  );

  /**
   * For tables that only have tenant_id (parceiros, fornecedores, etc.)
   * These are already "global" by nature — always filter by tenant.
   */
  const applyTenantFilter = useCallback(
    (query: SupabaseQuery): SupabaseQuery => {
      if (!activeTenantId) {
        return query.is('tenant_id', null);
      } // Silent during load
      if (!isValidUUID(activeTenantId)) {
        console.error('[useFarmFilter] Invalid activeTenantId format', { activeTenantId });
        return query.is('tenant_id', null);
      }
      return query.eq('tenant_id', activeTenantId);
    },
    [activeTenantId]
  );

  /**
   * Guard for INSERT operations.
   * In global mode, we cannot insert without a specific farm.
   * Returns true if a cadastro (create) is safe to proceed.
   */
  const canCreate = !isGlobalMode && isValidUUID(activeFarmId);

  /**
   * For new records: the fazenda_id and tenant_id to insert.
   * Null in global mode — components must guard with canCreate.
   */
  const insertPayload = {
    fazenda_id: isValidUUID(activeFarmId) ? activeFarmId : null,
    tenant_id: isValidUUID(activeTenantId) ? activeTenantId : null,
  };

  return {
    applyFarmFilter,
    applyTenantFilter,
    isGlobalMode,
    activeFarmId,
    activeTenantId,
    activeFarm,
    especieId,
    especies,
    farms,
    canCreate,
    insertPayload,
  };
};
