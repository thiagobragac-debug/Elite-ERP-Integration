import React, { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { Undo2 } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { traduzErroEstoque } from '../../../lib/estoqueErros';
import { restanteDevolucao } from '../utils/devolucao';
import { numeroBr } from '../../../utils/numeroDigitado';

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** EST-07: devolução ao fornecedor sem excluir a nota. */
export const DevolucaoModal: React.FC<{
  nota: { id: string; numero_nota: string; tenant_id: string };
  onClose: () => void;
}> = ({ nota, onClose }) => {
  const qc = useQueryClient();
  const [qtd, setQtd] = useState<Record<string, string>>({});
  const [lote, setLote] = useState<Record<string, string>>({});
  const [motivo, setMotivo] = useState('');

  const { data, error } = useQuery({
    queryKey: ['devolucao_nota', nota.id],
    retry: false,
    queryFn: async () => {
      const [itens, devs, rec] = await Promise.all([
        supabase
          .from('notas_entrada_itens')
          .select('id, produto_id, descricao, quantidade_estoque, lote, is_storable')
          .eq('tenant_id', nota.tenant_id)
          .eq('nota_id', nota.id),
        supabase
          .from('compras_devolucoes' as any)
          .select('id, tipo, itens, motivo, valor, created_at')
          .eq('tenant_id', nota.tenant_id)
          .eq('nota_id', nota.id)
          .order('created_at'),
        supabase
          .from('recebimentos_compra' as any)
          .select('resolucao, recebimentos_compra_itens(produto_id, quantidade)')
          .eq('tenant_id', nota.tenant_id)
          .eq('nota_id', nota.id)
          .limit(1),
      ]);
      if (itens.error || devs.error) {
        throw itens.error || devs.error;
      }
      return {
        itens: (itens.data || []) as any[],
        devs: (devs.data || []) as any[],
        // sem o recurso no banco, o servidor continua sendo quem limita
        recebimento: ((rec.data || []) as any[])[0] || null,
      };
    },
  });
  const restante = restanteDevolucao(data?.itens || [], data?.devs || [], data?.recebimento);

  const devolver = useMutation({
    mutationFn: async () => {
      if (Object.values(qtd).some((t) => t.trim() && !(numeroBr(t) >= 0))) {
        throw new Error('Quantidade inválida: use só números, como 1.250,50.');
      }
      const itens = Object.entries(qtd)
        .map(([item_id, t]) => ({
          item_id,
          quantidade: numeroBr(t),
          lote: lote[item_id] || null,
        }))
        .filter((i) => i.quantidade > 0);
      if (itens.length === 0) {
        throw new Error('Informe a quantidade devolvida.');
      }
      if (motivo.trim().length < 10) {
        throw new Error('Informe o motivo (mínimo de 10 caracteres).');
      }
      const r = await supabase.rpc('rpc_devolver_compra' as any, {
        p_nota_id: nota.id,
        p_itens: itens,
        p_motivo: motivo.trim(),
      });
      if (r.error) {
        throw r.error;
      }
      return r.data as any;
    },
    onSuccess: (r) => {
      toast.success(
        `Devolução registrada: ${brl(Number(r.abatido))} abatido das parcelas${
          Number(r.credito) > 0 ? ` e ${brl(Number(r.credito))} de crédito com o fornecedor.` : '.'
        }`,
        { duration: 8000 }
      );
      qc.invalidateQueries({ queryKey: ['purchasing_invoices'] });
      qc.invalidateQueries({ queryKey: ['devolucao_nota', nota.id] });
      onClose();
    },
    onError: (e: any) =>
      toast.error(traduzErroEstoque(e.message || '').replace(/^[A-Z_]{5,}:\s*/, '')),
  });

  return (
    <SidePanel
      isOpen
      icon={Undo2}
      onClose={onClose}
      onSubmit={(e: React.FormEvent) => {
        e.preventDefault();
        devolver.mutate();
      }}
      title={`Devolver ao fornecedor: NF ${nota.numero_nota}`}
      subtitle="A nota é mantida; o estoque sai e as parcelas em aberto são abatidas"
      loading={devolver.isPending}
      submitLabel="Registrar devolução"
    >
      {error ? (
        <p role="alert">A devolução ainda não está disponível neste banco.</p>
      ) : (
        <>
          {(data?.itens || []).map((i) => (
            <div key={i.id} className="tauze-input-grid grid-col-3">
              <div>
                <strong>{i.descricao}</strong>
                <br />
                <small>Disponível: {restante[i.id]?.toLocaleString('pt-BR')} (unidade base)</small>
              </div>
              <label className="tauze-label">
                Quantidade
                <input
                  className="tauze-input"
                  inputMode="decimal"
                  value={qtd[i.id] || ''}
                  onChange={(e) => setQtd({ ...qtd, [i.id]: e.target.value })}
                />
              </label>
              {i.is_storable && (
                <label className="tauze-label">
                  Lote
                  <input
                    className="tauze-input"
                    value={lote[i.id] ?? i.lote ?? ''}
                    onChange={(e) => setLote({ ...lote, [i.id]: e.target.value })}
                  />
                </label>
              )}
            </div>
          ))}
          <label className="tauze-label">
            Motivo
            <input
              className="tauze-input"
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
            />
          </label>
          {(data?.devs || []).length > 0 && (
            <ul>
              {data!.devs.map((d) => (
                <li key={d.id}>
                  {new Date(d.created_at).toLocaleDateString('pt-BR')} ·{' '}
                  {d.tipo === 'CREDITO' ? 'Crédito' : 'Devolução'} · {brl(Number(d.valor))} ·{' '}
                  {d.motivo}
                </li>
              ))}
            </ul>
          )}
        </>
      )}
    </SidePanel>
  );
};
