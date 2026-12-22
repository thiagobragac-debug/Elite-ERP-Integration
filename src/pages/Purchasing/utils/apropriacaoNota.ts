import { supabase } from '../../../lib/supabase';

/** Rateio de um pasto entre os lotes que estão nele, por cabeça; soma sempre 100. */
export function rateioPorCabeca(lotesDosAnimais: string[]) {
  const cabecas = new Map<string, number>();
  for (const lote of lotesDosAnimais) {
    cabecas.set(lote, (cabecas.get(lote) ?? 0) + 1);
  }
  const total = lotesDosAnimais.length;
  // no máximo 30 lotes por rateio: ficam os de mais cabeças
  const maiores = [...cabecas].sort((a, b) => b[1] - a[1]).slice(0, 30);
  const considerados = maiores.reduce((t, [, n]) => t + n, 0) || total;
  let resto = 100;
  return maiores.map(([lote_id, n], i) => {
    const percentual =
      i === maiores.length - 1
        ? Math.round(resto * 1000) / 1000
        : Math.round((n / considerados) * 100000) / 1000;
    resto -= percentual;
    return { lote_id, percentual };
  });
}

const SEM_FUNRURAL = 'tipo_retencao.is.null,tipo_retencao.not.like.FUNRURAL*';

/**
 * Leva o custo das parcelas de uma nota de despesa para um destino ("lote:id", "pasto:id" ou
 * "maquina:id"). Devolve a mensagem da falha, ou null quando deu certo.
 */
export async function apropriarNota(notaId: string, destino: string): Promise<string | null> {
  const [tipo, id] = destino.split(':');
  const { data: titulos, error } = await supabase
    .from('contas_pagar')
    .select('id')
    .eq('nota_entrada_id', notaId)
    // retenção de serviço faz parte do custo; Funrural não é rateável (mesma regra do financeiro)
    .or(SEM_FUNRURAL);
  if (error) {
    return error.message;
  }
  if (!titulos?.length) {
    return 'a nota não gerou contas a pagar';
  }

  if (tipo === 'maquina') {
    const r = await supabase
      .from('contas_pagar')
      .update({ maquina_id: id } as any)
      .eq('nota_entrada_id', notaId)
      .or(SEM_FUNRURAL)
      .select('id');
    return r.error?.message ?? (r.data?.length ? null : 'sem permissão para alterar o título');
  }

  let rateio = [{ lote_id: id, percentual: 100 }];
  if (tipo === 'pasto') {
    const { data: animais, error: erroAnimais } = await supabase
      .from('animais')
      .select('lote_id')
      .eq('pasto_id', id)
      .is('deleted_at', null)
      .in('status', ['ATIVO', 'QUARENTENA'])
      .not('lote_id', 'is', null);
    if (erroAnimais) {
      return erroAnimais.message;
    }
    if (!animais?.length) {
      return 'não há animais com lote neste pasto';
    }
    rateio = rateioPorCabeca(animais.map((a) => String(a.lote_id)));
  }

  for (const t of titulos) {
    const r = await supabase.rpc('financeiro_ratear_titulo' as any, {
      p_tipo: 'PAGAR',
      p_id: t.id,
      p_rateio: rateio,
      p_criterio: tipo === 'pasto' ? 'CABECAS' : null,
    });
    if (r.error) {
      return r.error.message;
    }
  }
  return null;
}
