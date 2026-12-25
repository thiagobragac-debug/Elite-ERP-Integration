import { useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { enfileirarOuExecutar, type LeituraCochoPayload } from '../../../lib/offlineJobHandlers';
import { cacheGet, cacheSet } from '../../../lib/offlineCache';
import { chaveCochoDia, comNotaNoQuadro } from '../../../lib/cochoOffline';
import type { CochoDia, CochoLote } from '../../../utils/cocho';

export interface NotaDoCocho {
  lote: CochoLote;
  nota: number;
  ajustePct: number;
  observacao: string;
}

/** Grava a nota do cocho (tela Nutrição e Campo); sem sinal, guarda e já mostra a nota no quadro. */
export function useSalvarNotaCocho({
  tenantId,
  fazendaId,
  data,
}: {
  tenantId: string | null;
  fazendaId: string | null;
  data: string;
}) {
  const queryClient = useQueryClient();
  return useMutation({
    // a gravação decide sozinha entre enviar e guardar: sem isto, sem sinal ela ficaria parada
    networkMode: 'always',
    mutationFn: async ({ lote, nota, ajustePct, observacao }: NotaDoCocho) => {
      // A hora fica gravada AGORA (no aparelho): se o envio for depois, o servidor sabe quando a nota foi dada.
      const registradaEm = new Date().toISOString();
      const payload: LeituraCochoPayload = {
        chave: `leitura:${lote.lote_id}:${data}:${registradaEm}`,
        tenantId: tenantId ?? '',
        loteId: lote.lote_id,
        data,
        nota,
        ajustePct,
        observacao: observacao.trim() || null,
        registradaEm,
      };
      const r = await enfileirarOuExecutar('leitura_cocho', {
        tenantId: tenantId ?? '',
        chave: payload.chave,
        label: `Nota do cocho · ${lote.nome}`,
        payload,
      });
      return { r, payload };
    },
    onSuccess: async ({ r, payload }) => {
      if (r === 'queued') {
        // Sem sinal: o quadro mostra a nota guardada e o envio acontece depois.
        const leitura = {
          nota: payload.nota,
          ajuste_pct: payload.ajustePct,
          observacao: payload.observacao,
        };
        queryClient.setQueriesData<CochoDia & { doCache?: string }>(
          { queryKey: ['cochoDia', tenantId] },
          (old) =>
            old ? { ...comNotaNoQuadro(old, payload.loteId, leitura), doCache: old.doCache } : old
        );
        const chave = chaveCochoDia(tenantId, fazendaId, data);
        const guardado = await cacheGet<CochoDia>(chave);
        if (guardado) {
          void cacheSet(chave, comNotaNoQuadro(guardado.data, payload.loteId, leitura));
        }
        toast('Sem sinal: a nota ficou guardada neste aparelho e será enviada depois.', {
          icon: '📴',
        });
      } else {
        queryClient.invalidateQueries({ queryKey: ['cochoDia'] });
        toast.success('Nota do cocho registrada.');
      }
    },
    onError: (err: any) => toast.error(`Não foi possível registrar a nota: ${err?.message || err}`),
  });
}
