import React, { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Coins, Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { getTodayStr } from '../../../utils/date';
import { dataBR, lerNumeroBR } from '../../../lib/marketIndicators';
import './RelacaoTrocaPanel.css';

export const PRODUTOS_MANUAIS = [
  { id: 'vaca_gorda', nome: 'Vaca gorda', unidade: 'R$/@' },
  { id: 'boi_magro', nome: 'Boi magro', unidade: 'R$/@' },
  { id: 'farelo_soja', nome: 'Farelo de soja', unidade: 'R$/saca' },
  { id: 'dolar', nome: 'Dólar', unidade: 'R$' },
] as const;

interface PrecoManual {
  id: string;
  produto: string;
  date: string;
  value: number;
}

/** Último preço lançado de cada produto (a lista vem do mais novo para o mais antigo). */
export const ultimoPorProduto = (linhas: PrecoManual[]): Map<string, PrecoManual> => {
  const m = new Map<string, PrecoManual>();
  for (const l of linhas) {
    if (!m.has(l.produto)) {
      m.set(l.produto, l);
    }
  }
  return m;
};

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * Preços que o próprio cliente digita para o que não tem coleta automática: vaca gorda, boi magro, farelo de soja
 * e dólar (MER-08). Ficam só do cliente; não entram nas contas de equilíbrio nem nos alertas.
 */
export const OutrosPrecosPanel: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const qc = useQueryClient();
  const podeEscrever = can('mercado', 'write');
  const podeExcluir = can('mercado', 'delete');
  const [produto, setProduto] = useState<string>(PRODUTOS_MANUAIS[0].id);
  const [dia, setDia] = useState(getTodayStr());
  const [valorTxt, setValorTxt] = useState('');

  const { data: linhas = [] } = useQuery({
    queryKey: ['mercado_precos_manuais', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('mercado_precos_manuais' as never)
        .select('id, produto, date, value')
        .eq('tenant_id', activeTenantId)
        .order('date', { ascending: false })
        .limit(100);
      if (error) {
        throw error;
      }
      return (data ?? []) as unknown as PrecoManual[];
    },
  });
  const ultimos = ultimoPorProduto(linhas);

  const gravar = useMutation({
    mutationFn: async () => {
      const v = lerNumeroBR(valorTxt);
      if (!(v > 0)) {
        throw new Error('Informe um preço maior que zero.');
      }
      const { error } = await supabase.from('mercado_precos_manuais' as never).insert({
        tenant_id: activeTenantId,
        produto,
        date: dia,
        value: Math.round(v * 100) / 100,
      } as never);
      if (error) {
        throw error.code === '23505'
          ? new Error('Já existe um preço desse produto nesse dia.')
          : error;
      }
    },
    onSuccess: () => {
      setValorTxt('');
      toast.success('Preço salvo.');
      qc.invalidateQueries({ queryKey: ['mercado_precos_manuais', activeTenantId] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const excluir = async (l: PrecoManual) => {
    const ok = await confirm({
      title: 'Excluir preço',
      description: 'O preço sai da lista. Esta ação não pode ser desfeita.',
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    const { error } = await supabase
      .from('mercado_precos_manuais' as never)
      .delete()
      .eq('id', l.id);
    if (error) {
      toast.error(error.message);
      return;
    }
    qc.invalidateQueries({ queryKey: ['mercado_precos_manuais', activeTenantId] });
  };

  return (
    <section className="intelligence-panel premium-card rtp" data-testid="outros-precos">
      <div className="rtp-head">
        <div className="title-info">
          <Coins size={20} className="text-brand" />
          <div>
            <h3>Outros preços (você digita)</h3>
            <p>
              Vaca gorda, boi magro, farelo de soja e dólar: sem coleta automática, ficam só com
              você
            </p>
          </div>
        </div>
      </div>
      <div className="rtp-grid">
        {PRODUTOS_MANUAIS.map((p) => {
          const u = ultimos.get(p.id);
          return (
            <div className="rtp-card" key={p.id}>
              <div className="rtp-nome">{p.nome}</div>
              <div className="rtp-valor">
                {u ? brl(Number(u.value)) : '—'} <span>{p.unidade}</span>
              </div>
              <div className="rtp-fonte">
                {u ? `lançado em ${dataBR(u.date)}` : 'Nenhum preço lançado'}
              </div>
              {u && podeExcluir && (
                <button
                  type="button"
                  className="glass-btn secondary"
                  aria-label={`Excluir último preço de ${p.nome}`}
                  onClick={() => excluir(u)}
                >
                  <Trash2 size={14} />
                </button>
              )}
            </div>
          );
        })}
      </div>
      {podeEscrever && (
        <form
          style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 12, alignItems: 'end' }}
          onSubmit={(e) => {
            e.preventDefault();
            if (!gravar.isPending) {
              gravar.mutate();
            }
          }}
        >
          <select
            className="tauze-input"
            value={produto}
            onChange={(e) => setProduto(e.target.value)}
            aria-label="Produto"
          >
            {PRODUTOS_MANUAIS.map((p) => (
              <option key={p.id} value={p.id}>
                {p.nome} ({p.unidade})
              </option>
            ))}
          </select>
          <input
            className="tauze-input"
            type="date"
            value={dia}
            max={getTodayStr()}
            onChange={(e) => setDia(e.target.value)}
            aria-label="Dia do preço"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Preço"
            value={valorTxt}
            onChange={(e) => setValorTxt(e.target.value)}
            aria-label="Preço"
          />
          <button type="submit" className="glass-btn primary" disabled={gravar.isPending}>
            Salvar preço
          </button>
        </form>
      )}
    </section>
  );
};
