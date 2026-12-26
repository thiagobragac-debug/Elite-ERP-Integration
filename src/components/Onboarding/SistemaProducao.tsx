import React from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { toast } from 'react-hot-toast';
import { ESPECIE_DO_CADASTRO } from '../../constants/especies';
import { supabase } from '../../lib/supabase';
import { SISTEMAS_PRODUCAO } from './sistemasProducao';

/**
 * E-02: "o que você faz" no primeiro acesso. Guarda a resposta, ajusta o peso de abate das fazendas que
 * ainda estão no padrão e cria os lotes iniciais quando a empresa ainda não tem nenhum.
 */
export const SistemaProducao: React.FC<{
  tenantId: string;
  atual: string;
  semLotes: boolean;
  /** A conta só cria bovinos: não precisa dizer de que criação é a pergunta. */
  soGado: boolean;
}> = ({ tenantId, atual, semLotes, soGado }) => {
  const qc = useQueryClient();
  const salvar = useMutation({
    mutationFn: async (id: string) => {
      const sistema = SISTEMAS_PRODUCAO.find((s) => s.id === id);
      if (!sistema) {
        return;
      }
      const { data, error: e1 } = await supabase
        .from('tenants')
        .select('settings')
        .eq('id', tenantId)
        .maybeSingle();
      if (e1) {
        throw e1;
      }
      const settings = { ...((data?.settings ?? {}) as Record<string, unknown>) };
      settings.sistema_producao = id;
      const { error } = await supabase.from('tenants').update({ settings }).eq('id', tenantId);
      if (error) {
        throw error;
      }
      // 450 é o padrão do banco: quem já escolheu outro peso fica como está
      const { error: e2 } = await supabase
        .from('fazendas')
        .update({ peso_abate_kg: sistema.pesoAbateKg })
        .eq('tenant_id', tenantId)
        .or('peso_abate_kg.is.null,peso_abate_kg.eq.450');
      if (e2) {
        throw e2;
      }
      if (semLotes) {
        const { data: fazendas, error: e3 } = await supabase
          .from('fazendas')
          .select('id')
          .eq('tenant_id', tenantId);
        if (e3) {
          throw e3;
        }
        if (fazendas?.length === 1) {
          const { error: e4 } = await (supabase as any).from('lotes').insert(
            sistema.lotes.map((nome) => ({
              tenant_id: tenantId,
              fazenda_id: fazendas[0].id,
              nome,
              ...ESPECIE_DO_CADASTRO,
            }))
          );
          if (e4) {
            throw e4;
          }
        }
      }
    },
    onSuccess: () => {
      toast.success('Sistema de produção salvo.');
      qc.invalidateQueries({ queryKey: ['primeiros_passos', tenantId] });
    },
    onError: () => toast.error('Não consegui salvar o sistema de produção.'),
  });

  return (
    <label
      style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 13, marginBottom: 12 }}
    >
      {soGado ? 'O que você faz?' : 'Como você trabalha com o gado?'}
      <select
        className="tauze-input"
        style={{ maxWidth: 260 }}
        value={atual}
        disabled={salvar.isPending}
        onChange={(e) => salvar.mutate(e.target.value)}
      >
        <option value="" disabled>
          Escolha…
        </option>
        {SISTEMAS_PRODUCAO.map((s) => (
          <option key={s.id} value={s.id}>
            {s.rotulo}
          </option>
        ))}
      </select>
    </label>
  );
};
