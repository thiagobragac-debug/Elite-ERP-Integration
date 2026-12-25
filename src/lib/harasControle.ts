/** Acompanhamento das éguas: a mesma lista e o mesmo lançamento para a tela do Haras e para o Campo. */
import { supabase } from './supabase';
import { chaveListaCampo, listaComCache } from './listaComCache';
import { enfileirarOuExecutar, type ControleDaEguaPayload } from './offlineJobHandlers';
import type { OfflineJob } from './offlineJobs';
import {
  diaCurto,
  cobriuAgora,
  FRESCO,
  type Acompanhamento,
  type DadosDoControle,
} from '../utils/haras';
import { hojeBrasilia } from '../utils/date';

export const chaveDoAcompanhamento = (tenantId: string, fazendaId: string | null): string =>
  chaveListaCampo('haras_acompanhamento', tenantId, fazendaId);

/** Uma lista de um item só, para usar a mesma cópia guardada das outras listas do Campo. */
export const buscarAcompanhamento = async (
  fazendaId: string | null
): Promise<{ data: Acompanhamento[] | null; error: unknown }> => {
  const { data, error } = await supabase.rpc('haras_acompanhamento', { p_fazenda: fazendaId });
  return { data: data ? [data as unknown as Acompanhamento] : null, error };
};

export const lerAcompanhamento = async (tenantId: string, fazendaId: string | null) => {
  const r = await listaComCache<Acompanhamento>(chaveDoAcompanhamento(tenantId, fazendaId), () =>
    buscarAcompanhamento(fazendaId)
  );
  return { dados: r.data?.[0] ?? null, doCache: r.doCache, salvoEm: r.salvoEm };
};

export const salvarControleDaEgua = (p: {
  tenantId: string;
  chave: string;
  egua: { id: string; nome: string };
  data: string;
  dados: DadosDoControle;
  observacao?: string;
}): Promise<'saved' | 'queued'> => {
  const { dados } = p;
  // na ovulação o folículo já se rompeu: a medida que ficou no campo não vale
  const mm = dados.ovulou ? null : Number(dados.foliculo) || null;
  const doEstoque = dados.feito === 'inseminou' && !!dados.semen && dados.semen !== FRESCO;
  const [produto, deposito] = doEstoque ? dados.semen.split('|') : [];
  const comGaranhao = cobriuAgora(dados.feito) || !!dados.garanhaoNome.trim();
  return enfileirarOuExecutar<ControleDaEguaPayload>('haras_controle', {
    tenantId: p.tenantId,
    chave: p.chave,
    label: `Controle da égua · ${p.egua.nome} · ${diaCurto(p.data, hojeBrasilia())}`,
    payload: {
      chave: p.chave,
      dados: {
        animal_id: p.egua.id,
        data: p.data,
        foliculo_mm: mm,
        edema: dados.edema || null,
        ovulou: dados.ovulou,
        feito: dados.feito,
        garanhao_id: comGaranhao ? dados.garanhaoId || null : null,
        garanhao_nome: comGaranhao ? dados.garanhaoNome.trim() : null,
        observacao: p.observacao?.trim() || null,
        ...(produto
          ? {
              semen_produto_id: produto,
              semen_deposito_id: deposito,
              semen_doses: Number(dados.doses) || 1,
            }
          : {}),
      },
    },
  });
};

/** Éguas com controle guardado neste aparelho, à espera de sinal: já foram feitas. */
export const comControleGuardado = (jobs: OfflineJob[]): Set<string> =>
  new Set(
    jobs
      .filter((j) => j.kind === 'haras_controle' && j.state === 'pending')
      .map((j) => (j.payload as ControleDaEguaPayload).dados.animal_id)
  );
