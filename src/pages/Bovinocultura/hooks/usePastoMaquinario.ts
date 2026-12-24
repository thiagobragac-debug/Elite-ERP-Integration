import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { hojeMaisDiasBrasilia } from '../../../utils/date';
import { lerTudo } from '../../../utils/supabasePaging';
import { custoDoApontamento, folhaRateadaNoCusteio } from '../../../utils/custoApontamento';

interface MaquinarioPasto {
  custo: number;
  horas: number;
  km: number;
  semCusto: number;
}

/**
 * Maquinário apontado direto no pasto (Frota > Apontamento de uso), últimos 12 meses.
 * Apontamento ligado a um LOTE não entra aqui: ele já compõe o custo do lote (mesma regra da
 * vw_frota_rateio, que dá o lote prioridade sobre o pasto, para não contar duas vezes).
 * Uma consulta só para a tela toda; falha silenciosa (o card só não mostra a linha).
 */
export const usePastoMaquinario = () => {
  const { activeTenantId } = useTenant();
  const { data } = useQuery({
    queryKey: ['pasto-maquinario', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const folhaRateada = await folhaRateadaNoCusteio(activeTenantId as string);
      const { data: linhas, error } = await lerTudo<any>(
        supabase
          .from('frota_apontamentos')
          .select('pasto_id, uso, custo_total, custo_operador, maquinas:maquina_id(tipo_medidor)')
          .eq('tenant_id', activeTenantId as string)
          .not('pasto_id', 'is', null)
          .is('lote_id', null)
          .gte('data', hojeMaisDiasBrasilia(-365))
          .order('id')
      );
      if (error) {
        return {} as Record<string, MaquinarioPasto>;
      }
      const mapa: Record<string, MaquinarioPasto> = {};
      (linhas || []).forEach((l: any) => {
        const m = (mapa[l.pasto_id] ||= { custo: 0, horas: 0, km: 0, semCusto: 0 });
        const uso = Number(l.uso) || 0;
        if (String(l.maquinas?.tipo_medidor || '').startsWith('Od')) {
          m.km += uso;
        } else {
          m.horas += uso;
        }
        if (l.custo_total === null || l.custo_total === undefined) {
          m.semCusto += 1;
        }
        m.custo += custoDoApontamento(l, folhaRateada) || 0;
      });
      return mapa;
    },
  });
  return data || ({} as Record<string, MaquinarioPasto>);
};
