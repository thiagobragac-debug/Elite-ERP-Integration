import { useQuery } from '@tanstack/react-query';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { buscarVacinas } from '../../lib/hojeNoCampo';
import { supabase } from '../../lib/supabase';
import { concordar } from '../../lib/concordar';
import { hojeBrasilia } from '../../utils/date';
import type { ManejoAgendado, ManejoDoCalendario } from '../../utils/harasPainel';

interface LinhaDaSaude {
  id: string;
  titulo: string | null;
  produto: string | null;
  tipo: string | null;
  data_manejo: string;
  calendario_item_id: string | null;
  alvo_qtd: number | null;
  animais: { nome: string | null; brinco: string } | null;
  lotes: { nome: string } | null;
}

/** Saúde e casco dos cavalos: o que venceu no calendário e o que foi agendado até hoje. */
export const useManejosDeHoje = (ligado: boolean) => {
  const { activeTenantId, activeFarmId, applyFarmFilter } = useFarmFilter();
  const hoje = hojeBrasilia();
  return useQuery({
    // começa por 'report': lançar o manejo já manda reler
    queryKey: ['report', 'haras-manejos-de-hoje', activeTenantId, activeFarmId, hoje],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const [vacinas, lista] = await Promise.all([
        buscarVacinas({
          tenantId: activeTenantId as string,
          fazendaId: activeFarmId || null,
          filtro: applyFarmFilter,
          especieId: 'equino',
        }),
        supabase.rpc('sanidade_listar_filtrado', {
          p_tenant_id: activeTenantId as string,
          p_fazenda_id: (activeFarmId || null) as string,
          p_termo: null as unknown as string,
          p_apenas_bloqueados: false,
          p_status: 'PENDENTE',
          p_tipos: null as unknown as string[],
          p_aba_protocolos: false,
          p_data_ini: null as unknown as string,
          p_data_fim: hoje,
          p_min_carencia: 0,
          p_hoje: hoje,
          p_limit: 200,
          p_offset: 0,
          p_especie: 'equino',
        }),
      ]);
      const erro = vacinas.error ?? lista.error;
      if (erro || !vacinas.data) {
        throw erro;
      }
      const calendario: ManejoDoCalendario[] = vacinas.data.map((v) => ({
        item_id: v.item_id,
        nome: v.nome,
        cavalos: v.animais.length,
        venceu: v.venceu,
        agendada: v.agendada,
      }));
      const noCalendario = new Set(calendario.map((m) => m.item_id));
      const linhas = ((lista.data as { rows?: LinhaDaSaude[] } | null)?.rows ??
        []) as LinhaDaSaude[];
      const agendados: ManejoAgendado[] = linhas
        // o agendado do calendário já está na linha do item
        .filter((s) => !s.calendario_item_id || !noCalendario.has(s.calendario_item_id))
        .map((s) => ({
          id: s.id,
          quem:
            s.animais?.nome ||
            s.animais?.brinco ||
            s.lotes?.nome ||
            (s.alvo_qtd ? concordar(`${s.alvo_qtd} cavalo(s)`) : 'Todos os cavalos'),
          nome: s.titulo || s.produto || s.tipo || 'Manejo',
          data: s.data_manejo.slice(0, 10),
        }));
      return { calendario, agendados };
    },
  });
};
