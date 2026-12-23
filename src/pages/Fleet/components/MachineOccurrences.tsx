import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { getTodayStr } from '../../../utils/date';
import {
  ContaPagarCampos,
  contaPagarInicial,
  faltaNaContaPagar,
  type DadosContaPagar,
} from '../../../components/Forms/ContaPagarCampos';
import { numeroBr } from '../../../utils/numeroDigitado';

const TIPOS_OCORRENCIA: Record<string, string> = {
  MULTA: 'Multa',
  SINISTRO: 'Sinistro',
  OUTRO: 'Outra ocorrência',
};

interface Ocorrencia {
  id: string;
  tipo: string;
  data: string;
  valor: number;
  descricao: string;
  conta_pagar_id: string | null;
}

const brl = (v: number) =>
  Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const dataBR = (iso: string) => iso.split('-').reverse().join('/');

/** Multas, sinistros e outras ocorrências da máquina, com a conta a pagar do valor (FRO-25 item 6). */
export const MachineOccurrences: React.FC<{ maquinaId: string }> = ({ maquinaId }) => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const { confirm } = useConfirm();
  const podeEscrever = can('frota', 'write');
  const [aberto, setAberto] = useState(false);
  const [tipo, setTipo] = useState('MULTA');
  const [data, setData] = useState(getTodayStr());
  const [valor, setValor] = useState('');
  const [descricao, setDescricao] = useState('');
  const [gerarConta, setGerarConta] = useState(false);
  const [conta, setConta] = useState<DadosContaPagar>(contaPagarInicial());

  const { data: lista } = useQuery({
    queryKey: ['frota_ocorrencias', maquinaId],
    queryFn: async () => {
      const { data: r, error } = await supabase
        .from('frota_ocorrencias' as never)
        .select('id, tipo, data, valor, descricao, conta_pagar_id')
        .eq('maquina_id', maquinaId)
        .order('data', { ascending: false });
      if (error) {
        throw error;
      }
      return (r ?? []) as unknown as Ocorrencia[];
    },
  });

  const salvar = useMutation({
    mutationFn: async () => {
      const v = valor.trim() ? numeroBr(valor) : 0;
      if (!(v >= 0)) {
        throw new Error('Valor inválido: use só números, como 1.250,50.');
      }
      if (!descricao.trim()) {
        throw new Error('Descreva a ocorrência.');
      }
      if (gerarConta) {
        if (!(v > 0)) {
          throw new Error('Informe o valor para gerar a conta a pagar.');
        }
        const falta = faltaNaContaPagar(conta, 'o fornecedor (órgão, seguradora)');
        if (falta) {
          throw new Error(falta);
        }
      }
      const { data: g, error } = await supabase
        .from('frota_ocorrencias' as never)
        .insert({
          tenant_id: activeTenantId,
          maquina_id: maquinaId,
          tipo,
          data,
          valor: v,
          descricao: descricao.trim(),
        } as never)
        .select('id')
        .single();
      if (error) {
        throw error;
      }
      if (gerarConta) {
        const { error: eConta } = await supabase.rpc(
          'gerar_conta_pagar_ocorrencia' as never,
          {
            p_id: (g as unknown as { id: string }).id,
            p_tenant_id: activeTenantId,
            p_fornecedor_id: conta.fornecedorId,
            p_vencimento: conta.vencimento,
            p_metodo: conta.metodo,
            p_documento: conta.documento || null,
          } as never
        );
        if (eConta) {
          throw new Error(`Ocorrência salva, mas a conta a pagar falhou: ${eConta.message}`);
        }
      }
    },
    onSuccess: () => {
      toast.success('Ocorrência registrada.');
      setAberto(false);
      setValor('');
      setDescricao('');
      setGerarConta(false);
      qc.invalidateQueries({ queryKey: ['frota_ocorrencias', maquinaId] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('frota_ocorrencias' as never)
        .delete()
        .eq('id', id);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['frota_ocorrencias', maquinaId] }),
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <div className="glass-card" style={{ padding: 16 }} data-testid="ocorrencias-maquina">
      <h4 className="tauze-label" style={{ marginTop: 0 }}>
        Multas e sinistros
      </h4>
      {lista && lista.length > 0 ? (
        <table style={{ width: '100%', fontSize: 13 }}>
          <tbody>
            {lista.map((o) => (
              <tr key={o.id}>
                <td>{dataBR(o.data)}</td>
                <td>{TIPOS_OCORRENCIA[o.tipo] ?? o.tipo}</td>
                <td>{o.descricao}</td>
                <td style={{ textAlign: 'right' }}>
                  {brl(o.valor)}
                  {o.conta_pagar_id ? ' · a pagar' : ''}
                </td>
                {podeEscrever && (
                  <td>
                    <button
                      type="button"
                      className="glass-btn secondary"
                      onClick={async () => {
                        const ok = await confirm({
                          title: 'Excluir ocorrência',
                          description:
                            'A ocorrência sai do histórico e a conta a pagar dela também é removida (se ainda não foi paga).',
                          confirmText: 'Excluir',
                          cancelText: 'Voltar',
                          variant: 'danger',
                        });
                        if (ok) {
                          excluir.mutate(o.id);
                        }
                      }}
                    >
                      Excluir
                    </button>
                  </td>
                )}
              </tr>
            ))}
          </tbody>
        </table>
      ) : (
        <p style={{ margin: 0, fontSize: 13 }}>Nenhuma ocorrência registrada para esta máquina.</p>
      )}
      {podeEscrever && !aberto && (
        <button
          type="button"
          className="glass-btn secondary"
          style={{ marginTop: 8 }}
          onClick={() => setAberto(true)}
        >
          Registrar ocorrência
        </button>
      )}
      {podeEscrever && aberto && (
        <div style={{ display: 'grid', gap: 8, marginTop: 8 }}>
          <select
            className="tauze-input"
            value={tipo}
            onChange={(e) => setTipo(e.target.value)}
            aria-label="Tipo da ocorrência"
          >
            {Object.entries(TIPOS_OCORRENCIA).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
          <input
            className="tauze-input"
            type="date"
            value={data}
            onChange={(e) => setData(e.target.value)}
            aria-label="Data"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Valor (R$)"
            value={valor}
            onChange={(e) => setValor(e.target.value)}
            aria-label="Valor"
          />
          <input
            className="tauze-input"
            placeholder="O que aconteceu (auto de infração, local, motorista)"
            value={descricao}
            onChange={(e) => setDescricao(e.target.value)}
            aria-label="Descrição"
          />
          <label style={{ fontSize: 13 }}>
            <input
              type="checkbox"
              checked={gerarConta}
              onChange={(e) => setGerarConta(e.target.checked)}
            />{' '}
            Gerar conta a pagar do valor
          </label>
          {gerarConta && (
            <ContaPagarCampos
              valor={conta}
              onChange={setConta}
              rotuloFornecedor="Órgão / seguradora / fornecedor"
              comDocumento
            />
          )}
          <div style={{ display: 'flex', gap: 8 }}>
            <button
              type="button"
              className="primary-btn"
              disabled={salvar.isPending}
              onClick={() => salvar.mutate()}
            >
              Salvar ocorrência
            </button>
            <button type="button" className="glass-btn secondary" onClick={() => setAberto(false)}>
              Cancelar
            </button>
          </div>
        </div>
      )}
    </div>
  );
};
