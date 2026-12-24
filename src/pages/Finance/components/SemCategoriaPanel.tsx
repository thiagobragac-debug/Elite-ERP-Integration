import { concordar } from '../../../lib/concordar';
import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Tags } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { formatDateBR } from '../../../utils/date';
import { traduzirErroFinanceiro } from '../titulos';

interface TituloSem {
  id: string;
  tabela: 'contas_pagar' | 'contas_receber';
  descricao: string | null;
  valor: number;
  data: string | null;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Títulos sem categoria do período do DRE, com a escolha da categoria ali mesmo. */
export const SemCategoriaPanel: React.FC<{
  aberto: boolean;
  inicio: string;
  fim: string;
  onClose: () => void;
}> = ({ aberto, inicio, fim, onClose }) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const { can } = usePermissions();
  const queryClient = useQueryClient();
  const [escolha, setEscolha] = useState<Record<string, string>>({});
  const [salvando, setSalvando] = useState(false);
  const podeEditar = can('financeiro', 'write');

  const { data: titulos = [], isLoading } = useQuery({
    queryKey: ['financeiro_dre', 'sem_categoria', activeTenantId, activeFarmId, inicio, fim],
    enabled: aberto && !!activeTenantId,
    queryFn: async () => {
      const busca = async (tabela: TituloSem['tabela']) => {
        let q = supabase
          .from(tabela)
          .select('id, descricao, valor_total, valor_original, data_emissao, created_at')
          .eq('tenant_id', activeTenantId as string)
          .is('categoria_id', null)
          .neq('status', 'CANCELADO')
          // sem emissão, a competência é o dia em que foi lançado (a mesma regra do servidor)
          .or(
            `and(data_emissao.gte.${inicio},data_emissao.lte.${fim}),and(data_emissao.is.null,created_at.gte.${inicio}T00:00:00-03:00,created_at.lte.${fim}T23:59:59-03:00)`
          )
          .order('data_emissao', { ascending: false })
          .limit(100);
        if (tabela === 'contas_pagar') {
          q = q.is('financiamento_id', null).is('compra_id', null);
        }
        if (activeFarmId) {
          q = q.eq('fazenda_id', activeFarmId);
        }
        const { data, error } = await q;
        if (error) {
          throw error;
        }
        return ((data || []) as any[]).map(
          (t): TituloSem => ({
            id: t.id,
            tabela,
            descricao: t.descricao,
            valor: Number(t.valor_original ?? t.valor_total ?? 0),
            data: t.data_emissao || String(t.created_at || '').slice(0, 10) || null,
          })
        );
      };
      return [...(await busca('contas_pagar')), ...(await busca('contas_receber'))];
    },
  });

  const { data: categorias = [] } = useQuery({
    queryKey: ['categorias_financeiras', activeTenantId],
    enabled: aberto && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('categorias_sistema')
        .select('id, nome, tipo_financeiro')
        .eq('tenant_id', activeTenantId as string)
        .eq('modulo', 'financeiro')
        .eq('is_active', true)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string; tipo_financeiro: string | null }[];
    },
  });

  const salvar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    const mudancas = titulos.filter((t) => escolha[t.id]);
    if (mudancas.length === 0) {
      toast.error('Escolha a categoria de pelo menos um lançamento.');
      return;
    }
    setSalvando(true);
    try {
      for (const t of mudancas) {
        const { data, error } = await supabase
          .from(t.tabela)
          .update({ categoria_id: escolha[t.id] })
          .eq('id', t.id)
          .eq('tenant_id', activeTenantId as string)
          .select('id');
        if (error) {
          throw error;
        }
        if (!data || data.length === 0) {
          throw new Error('Seu perfil não pode alterar este lançamento.');
        }
      }
      toast.success(concordar(`${mudancas.length} lançamento(s) classificado(s).`));
      setEscolha({});
      onClose();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      queryClient.invalidateQueries({ queryKey: ['financeiro_dre'] });
      queryClient.invalidateQueries({ queryKey: ['report', 'contas-pagar'] });
      setSalvando(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={aberto}
      onClose={onClose}
      onSubmit={salvar}
      title="Lançamentos sem categoria"
      subtitle="A categoria define a linha do DRE e a natureza no LCDPR."
      icon={Tags}
      loading={salvando}
      submitLabel="Salvar categorias"
      hideSubmit={!podeEditar}
    >
      <section className="tauze-form-section">
        {isLoading && <div style={{ fontSize: 13 }}>Carregando...</div>}
        {!isLoading && titulos.length === 0 && (
          <div style={{ fontSize: 13 }}>Nenhum lançamento sem categoria neste período.</div>
        )}
        {titulos.map((t) => {
          const tipo = t.tabela === 'contas_pagar' ? 'DESPESA' : 'RECEITA';
          return (
            <div
              key={t.id}
              style={{ padding: '12px 0', borderBottom: '1px solid hsl(var(--border))' }}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', gap: 12 }}>
                <span style={{ fontSize: 13, fontWeight: 600 }}>
                  {t.descricao || 'Sem descrição'}
                </span>
                <span style={{ fontSize: 13, whiteSpace: 'nowrap' }}>{brl(t.valor)}</span>
              </div>
              <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', margin: '2px 0 8px' }}>
                {tipo === 'DESPESA' ? 'A pagar' : 'A receber'}
                {t.data ? ` · ${formatDateBR(t.data)}` : ''}
              </div>
              {podeEditar && (
                <SearchableSelect
                  value={escolha[t.id] || ''}
                  onChange={(v: string) => setEscolha((s) => ({ ...s, [t.id]: v }))}
                  options={categorias
                    .filter((c) => !c.tipo_financeiro || c.tipo_financeiro === tipo)
                    .map((c) => ({ value: c.id, label: c.nome }))}
                  placeholder="Escolha a categoria..."
                />
              )}
            </div>
          );
        })}
      </section>
    </SidePanel>
  );
};
