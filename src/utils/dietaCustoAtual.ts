// NUT-07: custo/kg ATUAL da dieta (custo médio de hoje dos insumos) no lugar da foto do cadastro.

interface LinhaDieta {
  id: string;
  custo_por_kg?: number | string | null;
  [k: string]: unknown;
}

/**
 * Troca `custo_por_kg` pelo custo atual (vw_dieta_custo_atual) e guarda o do cadastro em `custo_cadastro_kg`.
 * Sem custo atual (insumo sem custo, erro na consulta, view ausente) a linha fica como estava.
 */
export async function aplicarCustoAtual<T extends LinhaDieta>(
  supabase: any,
  rows: T[]
): Promise<(T & { custo_cadastro_kg?: number | null; custo_atual_kg?: number | null })[]> {
  const ids = Array.from(new Set(rows.map((r) => r.id).filter(Boolean)));
  if (ids.length === 0) {
    return rows;
  }
  const atual = new Map<string, number>();
  try {
    for (let i = 0; i < ids.length; i += 150) {
      const { data, error } = await supabase
        .from('vw_dieta_custo_atual')
        .select('dieta_id, custo_atual_kg')
        .in('dieta_id', ids.slice(i, i + 150));
      if (error || !Array.isArray(data)) {
        return rows;
      }
      data.forEach((r: any) => {
        if (r.custo_atual_kg != null && Number(r.custo_atual_kg) > 0) {
          atual.set(String(r.dieta_id), Number(r.custo_atual_kg));
        }
      });
    }
  } catch {
    return rows;
  }
  return rows.map((r) => {
    const a = atual.get(String(r.id));
    return a == null
      ? r
      : {
          ...r,
          custo_cadastro_kg: r.custo_por_kg == null ? null : Number(r.custo_por_kg),
          custo_atual_kg: a,
          custo_por_kg: a,
        };
  });
}
