import { useEffect, useState } from 'react';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { montarChecklist, type ItemChecklist } from './checklistAdministracao';

/* eslint-disable @typescript-eslint/no-explicit-any */
export function useChecklistAdministracao(): { itens: ItemChecklist[]; carregando: boolean } {
  const { activeTenantId } = useFarmFilter();
  const [itens, setItens] = useState<ItemChecklist[]>([]);
  const [carregando, setCarregando] = useState(true);

  useEffect(() => {
    if (!activeTenantId) {
      return;
    }
    let cancelado = false;
    (async () => {
      const sb = supabase as any;
      const [seg, usuarios, perfis, fechados] = await Promise.all([
        sb
          .from('tenant_security_settings')
          .select('*')
          .eq('tenant_id', activeTenantId)
          .maybeSingle(),
        sb.from('profiles_view').select('id, mfa_enabled, status').eq('tenant_id', activeTenantId),
        sb.from('perfis_usuario').select('permissoes').eq('tenant_id', activeTenantId),
        sb
          .from('periodos_contabeis')
          .select('ano, mes')
          .eq('tenant_id', activeTenantId)
          .eq('status', 'FECHADO')
          .order('ano', { ascending: false })
          .order('mes', { ascending: false })
          .limit(1),
      ]);
      if (cancelado) {
        return;
      }
      const ativos = ((usuarios.data || []) as any[]).filter((u) => u.status !== 'inactive');
      const ult = (fechados.data || [])[0] as { ano: number; mes: number } | undefined;
      setItens(
        montarChecklist({
          seguranca: seg.data ?? null,
          usuariosAtivos: ativos.length,
          usuariosComMfa: ativos.filter((u) => u.mfa_enabled).length,
          perfis: (perfis.data || []) as any[],
          ultimoMesFechado: ult ? `${String(ult.mes).padStart(2, '0')}/${ult.ano}` : null,
        })
      );
      setCarregando(false);
    })();
    return () => {
      cancelado = true;
    };
  }, [activeTenantId]);

  return { itens, carregando };
}
