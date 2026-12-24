/**
 * Hook for handling payment mutations (create, update, delete)
 */

import { quantos } from '../../../lib/concordar';
import { useRef } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import toast from 'react-hot-toast';
import type { Account } from './types';
import { salvarTitulo, traduzirErroFinanceiro, type TituloFormData } from '../titulos';

export function usePaymentMutation(selectedBill: Account | null, onSuccess: () => void) {
  const queryClient = useQueryClient();
  // PCT-38/INT-20: uma chave por lançamento; o reenvio (duplo clique, rede) não duplica as parcelas
  const chaveIdem = useRef<string>(crypto.randomUUID());
  const { canCreate, insertPayload, activeTenantId: tenantId } = useFarmFilter();

  const refrescar = () => {
    queryClient.invalidateQueries({ queryKey: ['report'] });
    queryClient.invalidateQueries({ queryKey: ['contas-bancarias'] });
  };

  const saveMutation = useMutation({
    mutationFn: async (formData: TituloFormData) => {
      const resultado = await salvarTitulo({
        tipo: 'payable',
        dados: formData,
        tenantId: tenantId as string,
        id: selectedBill?.id ?? null,
        insertPayload: insertPayload as Record<string, unknown>,
        chaveIdem: chaveIdem.current,
      });

      // A fila de aprovação é preenchida no servidor (gatilho de contas_pagar, PCT-04/FIN-07): o
      // cliente não decide mais se o título precisa de alçada.
      return resultado;
    },
    onSuccess: (resultado) => {
      chaveIdem.current = crypto.randomUUID();
      refrescar();
      onSuccess();
      if (resultado.baixaFalhou) {
        toast(
          `Título lançado, mas a baixa não foi registrada: ${resultado.baixaFalhou} Use "Liquidar" na lista.`,
          { icon: '⚠️', duration: 8000 }
        );
      } else if (resultado.parcelasCriadas) {
        toast.success(
          `${quantos(resultado.parcelasCriadas, 'parcela lançada', 'parcelas lançadas')} com sucesso!`
        );
      } else {
        toast.success('Título salvo com sucesso!');
      }
    },
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('contas_pagar')
        .delete()
        .eq('id', id)
        .eq('tenant_id', tenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      refrescar();
      toast.success('Título excluído com sucesso!');
    },
    onError: (err: unknown) => {
      toast.error(`Não foi possível excluir: ${traduzirErroFinanceiro(err)}`);
    },
  });

  /** Quem chama (o formulário) captura o erro, mostra a mensagem e mantém o rascunho. */
  const handleSubmit = async (formData: TituloFormData) => {
    if (!canCreate && !selectedBill) {
      throw new Error(
        'Selecione uma unidade específica para registrar uma nova conta. Em “Todas as fazendas”, a fazenda devedora deve ser definida.'
      );
    }
    await saveMutation.mutateAsync(formData);
  };

  return {
    saveMutation,
    deleteMutation,
    handleSubmit,
    isSubmitting: saveMutation.isPending || deleteMutation.isPending,
  };
}
