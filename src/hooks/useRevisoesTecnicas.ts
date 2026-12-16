import { useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useTenant } from '../contexts/TenantContext';

export interface ResponsavelTecnico {
  id: string;
  nome: string;
  registro_profissional: string | null;
}

type Rpc = (
  n: string,
  a: Record<string, unknown>
) => PromiseLike<{ data: unknown; error: { message: string } | null }>;
const rpc = (n: string, a: Record<string, unknown>) => (supabase.rpc as unknown as Rpc)(n, a);

/** SAN-12/REP-21: responsáveis técnicos do cliente e modelos de protocolo já revisados por ele. */
export function useRevisoesTecnicas() {
  const { activeTenantId } = useTenant();
  const qc = useQueryClient();
  const { data } = useQuery({
    queryKey: ['revisoes_tecnicas', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 30_000,
    queryFn: async () => {
      const db = supabase as unknown as {
        from: (t: string) => {
          select: (c: string) => PromiseLike<{ data: unknown[] | null }> & {
            eq: (
              k: string,
              v: unknown
            ) => PromiseLike<{ data: unknown[] | null }> & {
              is: (k: string, v: null) => PromiseLike<{ data: unknown[] | null }>;
            };
          };
        };
      };
      const [rt, rv] = await Promise.all([
        db
          .from('responsaveis_tecnicos')
          .select('id, nome, registro_profissional')
          .eq('ativo', true)
          .is('deleted_at', null),
        db.from('protocolo_template_revisoes').select('template_id'),
      ]);
      return {
        responsaveis: (rt.data ?? []) as ResponsavelTecnico[],
        revisados: new Set(
          ((rv.data ?? []) as Array<{ template_id: string }>).map((r) => r.template_id)
        ),
      };
    },
  });
  const recarrega = () => qc.invalidateQueries({ queryKey: ['revisoes_tecnicas', activeTenantId] });
  return {
    responsaveis: data?.responsaveis ?? [],
    revisados: data?.revisados ?? new Set<string>(),
    cadastrarResponsavel: async (nome: string, registro: string) => {
      const { error } = await rpc('responsavel_tecnico_salvar', {
        p_id: null,
        p_nome: nome,
        p_registro: registro,
        p_ativo: true,
      });
      if (error) {
        throw new Error(error.message);
      }
      await recarrega();
    },
    revisar: async (templateId: string, responsavelId: string) => {
      const { error } = await rpc('protocolo_template_revisar', {
        p_template_id: templateId,
        p_responsavel_id: responsavelId,
      });
      if (error) {
        throw new Error(error.message);
      }
      await recarrega();
    },
  };
}
