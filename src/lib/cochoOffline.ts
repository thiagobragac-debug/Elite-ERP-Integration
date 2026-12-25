import { supabase } from './supabase';
import { lerComSinal } from './conexao';
import { cacheGet, cacheSet } from './offlineCache';
import { chaveListaCampo } from './listaComCache';
import type { CochoDia } from '../utils/cocho';

/** Chave do quadro do cocho guardado no aparelho (por empresa, fazenda e dia). */
export const chaveCochoDia = (
  tenantId: string | null | undefined,
  fazendaId: string | null | undefined,
  data: string
): string => chaveListaCampo('cocho-dia', tenantId, fazendaId, data);

/** Mostra no quadro a nota que ficou guardada no aparelho (ainda sem envio), para o tratador ver que registrou. */
export function comNotaNoQuadro(
  quadro: CochoDia,
  loteId: string,
  leitura: { nota: number; ajuste_pct: number; observacao: string | null }
): CochoDia {
  return {
    ...quadro,
    lotes: quadro.lotes.map((l) => (l.lote_id === loteId ? { ...l, leitura_do_dia: leitura } : l)),
  };
}

/** Idem para a sobra de um trato guardada no aparelho. */
export function comSobraNoQuadro(
  quadro: CochoDia,
  tratoId: string,
  sobraKg: number | null
): CochoDia {
  return {
    ...quadro,
    lotes: quadro.lotes.map((l) =>
      l.ultimo_trato?.trato_id === tratoId
        ? { ...l, ultimo_trato: { ...l.ultimo_trato, sobra_kg: sobraKg } }
        : l
    ),
  };
}

/** Quantos dias para trás o Trato aceita a cópia do quadro: quem saiu cedo e sem sinal só tem a de ontem. */
const DIAS_DA_COPIA = 7;

/**
 * Lotes do dia para lançar o trato. Sem sinal vale a cópia de hoje ou, na falta dela, a mais recente dos
 * últimos dias, sem os tratos e as notas daquele dia.
 */
export async function lerQuadroDoTrato(
  tenantId: string,
  fazendaId: string | null,
  hoje: string
): Promise<{ quadro: CochoDia; salvoEm: string | null } | null> {
  const res = await lerComSinal(
    async () =>
      (await (supabase as any).rpc('get_cocho_dia', {
        p_tenant_id: tenantId,
        p_fazenda_id: fazendaId,
        p_data: hoje,
      })) as { data: CochoDia | null; error: unknown }
  ).catch(() => null);
  if (res?.data && !res.error) {
    void cacheSet(chaveCochoDia(tenantId, fazendaId, hoje), res.data);
    return { quadro: res.data, salvoEm: null };
  }
  for (let i = 0; i <= DIAS_DA_COPIA; i++) {
    const d = new Date(`${hoje}T12:00:00Z`);
    d.setUTCDate(d.getUTCDate() - i);
    // eslint-disable-next-line no-await-in-loop -- para no primeiro dia que tiver cópia
    const copia = await cacheGet<CochoDia>(
      chaveCochoDia(tenantId, fazendaId, d.toISOString().slice(0, 10))
    );
    if (copia) {
      return {
        salvoEm: copia.savedAt,
        quadro: i === 0 ? copia.data : quadroDeOutroDia(copia.data, hoje),
      };
    }
  }
  return null;
}

const quadroDeOutroDia = (quadro: CochoDia, hoje: string): CochoDia => ({
  ...quadro,
  data: hoje,
  lotes: quadro.lotes.map((l) => ({
    ...l,
    leitura_do_dia: null,
    hoje: {
      tratos: 0,
      numeros: [],
      previsto_kg: null,
      fornecido_kg: 0,
      fornecido_com_previsto_kg: null,
    },
  })),
});
