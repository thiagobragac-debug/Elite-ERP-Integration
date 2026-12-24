import { quantos } from './concordar';
import { supabase } from './supabase';

/** Fazenda do documento com inscrição e município; no modo geral, as fazendas que a pessoa enxerga. */
export async function descreverFazenda(
  tenantId: string,
  fazendaId: string | null
): Promise<string> {
  let q = supabase
    .from('fazendas')
    .select('id, nome, ie_produtor, municipio, uf')
    .eq('tenant_id', tenantId);
  if (fazendaId) {
    q = q.eq('id', fazendaId);
  }
  const { data, error } = await q.order('nome').order('id');
  if (error) {
    throw new Error(error.message);
  }
  const f = data?.[0];
  if (fazendaId && f) {
    return [
      f.nome,
      f.ie_produtor && `IE ${f.ie_produtor}`,
      f.municipio && [f.municipio, f.uf].filter(Boolean).join('/'),
    ]
      .filter(Boolean)
      .join(' · ');
  }
  const nomes = (data ?? []).map((x) => x.nome);
  return nomes.length > 6
    ? quantos(nomes.length, 'fazenda', 'fazendas')
    : `${nomes.length === 1 ? 'Fazenda' : 'Fazendas'}: ${nomes.join(', ')}`;
}
