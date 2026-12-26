import { semSinalAgora } from '../../../lib/conexao';
import { supabase } from '../../../lib/supabase';
import { getTodayStr } from '../../../utils/date';
import { perguntar } from '../../../lib/dialogos';
import { medidorAtual, unidadeMedidor, type MaquinaMedidor } from '../../../utils/manutencaoFrota';

interface LeituraInformada {
  maquinaId: string;
  data: string;
  leitura?: number | null;
  /** uso do apontamento (só conta para veículo; em horas o limite é o dia de 24 h) */
  uso?: number | null;
  /** lançamento que está sendo corrigido (não se compara com ele mesmo) */
  registroId?: string;
  maquina?: MaquinaMedidor | null;
}

const n = (v: number) => v.toLocaleString('pt-BR', { maximumFractionDigits: 1 });
/** Um mês rodando sem parar: sem sinal não se sabe quando foi a última leitura, só o salto evidente. */
const SALTO_SEM_SINAL = { h: 720, km: 36000 };
const KM_POR_DIA = 1200;
const ESPERA_MS = 5000;

/** Conferência no próprio aparelho, com a última leitura guardada nele. */
export function avisoLeituraSemSinal({
  leitura,
  uso,
  maquina,
  data,
}: LeituraInformada): string | null {
  if (!maquina) {
    return null;
  }
  const un = unidadeMedidor(maquina);
  const atual = medidorAtual(maquina);
  const salto = Number(leitura || 0) - atual;
  if (atual > 0 && salto > SALTO_SEM_SINAL[un]) {
    return `A leitura ${n(Number(leitura))} ${un} está ${n(salto)} ${un} acima da última conhecida (${n(atual)} ${un}). Confira se não há um dígito a mais; se estiver certa, diga o motivo.`;
  }
  // no dia de hoje o medidor não anda para trás; em dia passado, a leitura menor é normal
  if (Number(leitura) > 0 && salto < 0 && data === getTodayStr()) {
    return `A leitura ${n(Number(leitura))} ${un} é menor que a última conhecida (${n(atual)} ${un}). Confira o número; se estiver certo, diga o motivo.`;
  }
  if (un === 'km' && !leitura && Number(uso || 0) > KM_POR_DIA) {
    return `${n(Number(uso))} km num dia é mais do que um veículo roda. Confira o número; se estiver certo, diga o motivo.`;
  }
  return null;
}

/** O que há de estranho na leitura (o servidor compara com a última; sem sinal, o aparelho). */
export async function conferirLeitura(l: LeituraInformada): Promise<string | null> {
  if (!(Number(l.leitura) > 0) && !(Number(l.uso) > 0)) {
    return null;
  }
  if (!semSinalAgora()) {
    try {
      const res: any = await Promise.race([
        supabase.rpc(
          'frota_leitura_suspeita' as never,
          {
            p_maquina: l.maquinaId,
            p_data: l.data,
            p_leitura: l.leitura ?? null,
            p_registro: l.registroId ?? null,
            p_uso: l.uso ?? null,
          } as never
        ),
        new Promise((r) => {
          setTimeout(() => r({ error: 'demorou' }), ESPERA_MS);
        }),
      ]);
      if (res && !res.error) {
        return typeof res.data === 'string' && res.data ? res.data : null;
      }
    } catch {
      // sem resposta: confere no aparelho
    }
  }
  return avisoLeituraSemSinal(l);
}

/**
 * FRO-02: leitura muito acima da última pede confirmação com motivo antes de salvar. Devolve o motivo,
 * ou undefined quando a leitura é normal. Lança se a pessoa preferiu corrigir.
 */
export async function motivoDaLeitura(l: LeituraInformada): Promise<string | undefined> {
  const aviso = await conferirLeitura(l);
  if (!aviso) {
    return undefined;
  }
  const motivo = await perguntar(aviso.charAt(0).toUpperCase() + aviso.slice(1), {
    titulo: 'Confira a leitura do medidor',
    rotulo: 'Motivo',
    minimo: 3,
    confirmar: 'A leitura está certa',
    cancelar: 'Corrigir',
  });
  if (!motivo?.trim()) {
    throw new Error('confira a leitura do medidor e salve de novo.');
  }
  return motivo.trim();
}
