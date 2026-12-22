import { supabase } from './supabase';
import { addDaysISO } from '../utils/zootecnia';

/** BOV-B-06: abortos da organização/fazenda nos 30 dias até a data (inclui o que acabou de ser salvo). */
export async function contarAbortosRecentes(
  tenantId: string,
  fazendaId: string | null,
  data: string
): Promise<number> {
  let q = supabase
    .from('eventos_reprodutivos')
    .select('id', { count: 'exact', head: true })
    .eq('tenant_id', tenantId)
    .eq('resultado', 'Aborto')
    .is('deleted_at', null)
    .gte('data_evento', addDaysISO(data, -30) ?? data)
    .lte('data_evento', data);
  if (fazendaId) {
    q = q.eq('fazenda_id', fazendaId);
  }
  const { count } = await q;
  return count ?? 0;
}

/** Abre o caso clínico e agenda o exame pendente da matriz que abortou. */
export async function abrirInvestigacaoDeAborto(p: {
  tenantId: string;
  fazendaId: string;
  animalId: string;
  data: string;
}): Promise<void> {
  const caso = await (supabase as any).from('sanidade_casos').insert({
    tenant_id: p.tenantId,
    fazenda_id: p.fazendaId,
    animal_id: p.animalId,
    descricao:
      'Aborto: investigar causa (brucelose, leptospirose, BVD, neosporose). Isolar a matriz e a placenta.',
    data_inicio: p.data,
    gravidade: 2,
    status: 'ABERTO',
  });
  if (caso.error) {
    throw caso.error;
  }
  const exame = await (supabase as any).rpc('register_health_event', {
    p_payload: [
      {
        animal_id: p.animalId,
        titulo: 'Exame pós-aborto (brucelose e leptospirose)',
        tipo: 'exame',
        status: 'PENDENTE',
        data_manejo: p.data,
      },
    ],
    p_tenant_id: p.tenantId,
    p_fazenda_id: p.fazendaId,
  });
  if (exame.error) {
    throw exame.error;
  }
}
