import React, { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Coins, Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { getTodayStr, hojeMaisDiasBrasilia } from '../../../utils/date';
import { useMarketIndicadores } from '../../../hooks/useMarketIndicadores';
import {
  custoMedioEstoque,
  dataBR,
  indicadorPorId,
  lerNumeroBR,
  precoMedioDiesel,
} from '../../../lib/marketIndicators';
import { lerTudo } from '../../../utils/supabasePaging';
import './RelacaoTrocaPanel.css';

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

/** Preços calculados dos dados do cliente (indicadores INTERNO): diesel dos abastecimentos e custo médio do estoque. */
function useIndicadoresInternos(tenantId: string | null | undefined) {
  return useQuery({
    queryKey: ['mercado_indicadores_internos', tenantId],
    enabled: !!tenantId,
    staleTime: 5 * 60_000,
    queryFn: async () => {
      const desde = hojeMaisDiasBrasilia(-30);
      const estoque = (colunas: string) =>
        lerTudo<any>(
          (supabase as any)
            .from('produtos')
            .select(colunas)
            .eq('tenant_id', tenantId as string)
            .is('deleted_at', null)
            .gt('estoque_atual', 0)
            .order('id')
        );
      const [ab, est] = await Promise.all([
        lerTudo<any>(
          supabase
            .from('abastecimentos')
            .select('litros, valor_total, tipo_combustivel, valor_combustivel, litros_combustivel')
            .eq('tenant_id', tenantId as string)
            .gte('data', desde)
            .order('id')
        ),
        estoque('nome, unidade_medida, custo_medio, estoque_atual, categoria_mercado').then((r) =>
          // coluna ainda não existe no banco: segue só pelo nome
          r.error ? estoque('nome, unidade_medida, custo_medio, estoque_atual') : r
        ),
      ]);
      if (ab.error) {
        throw ab.error;
      }
      if (est.error) {
        throw est.error;
      }
      const itens = (est.data ?? []) as unknown as Parameters<typeof custoMedioEstoque>[0];
      const diesel = precoMedioDiesel(ab.data ?? []);
      return {
        diesel_cliente: diesel === null ? null : { valor: diesel, unidade: 'R$/L' },
        milho_cliente: custoMedioEstoque(itens, /milho/i, 'MILHO_GRAO'),
        racao_cliente: custoMedioEstoque(itens, /ra[cç][aã]o/i, 'RACAO'),
      } as Record<string, { valor: number; unidade: string } | null>;
    },
  });
}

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
  const catalogo = useMarketIndicadores();
  const manuais = catalogo.filter((i) => i.ativo && i.origem === 'MANUAL');
  const internos = catalogo.filter((i) => i.ativo && i.origem === 'INTERNO');
  const { data: valoresInternos } = useIndicadoresInternos(activeTenantId);
  const [produtoEscolhido, setProdutoEscolhido] = useState('');
  const produto = produtoEscolhido || manuais[0]?.id || '';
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
              você. Abaixo, o que o sistema calcula dos seus dados (diesel, milho e ração).
            </p>
          </div>
        </div>
      </div>
      <div className="rtp-grid">
        {manuais.map((p) => {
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
      {internos.length > 0 && (
        <div className="rtp-grid" data-testid="indicadores-internos" style={{ marginTop: 12 }}>
          {internos.map((i) => {
            const v = valoresInternos?.[i.id] ?? null;
            return (
              <div className="rtp-card" key={i.id}>
                <div className="rtp-nome">{i.nome}</div>
                <div className="rtp-valor">
                  {v ? brl(v.valor) : '—'} <span>{v ? v.unidade : i.unidade}</span>
                </div>
                <div className="rtp-fonte">
                  {v
                    ? `origem: ${indicadorPorId(i.id)?.fonte ?? i.fonte}`
                    : 'Sem dados nos seus lançamentos'}
                </div>
              </div>
            );
          })}
        </div>
      )}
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
            onChange={(e) => setProdutoEscolhido(e.target.value)}
            aria-label="Produto"
          >
            {manuais.map((p) => (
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
