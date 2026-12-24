/** FIN-14: contas a pagar recorrentes (energia, arrendamento, mensalidades). */
import { lerTudo } from '../../../utils/supabasePaging';
import { concordar } from '../../../lib/concordar';
import React, { useEffect, useState } from 'react';
import { Repeat, Edit3, Ban, Plus } from 'lucide-react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { DateInput } from '../../../components/Form/DateInput';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { supabase } from '../../../lib/supabase';
import { useTenantFarm } from '../../../contexts/TenantContext';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { traduzirErroFinanceiro } from '../titulos';
import { descreverPeriodo, validarRecorrencia, type RecorrenciaForm } from '../recorrencia';
import { CampoNumero, CampoMoeda } from '../../../components/Form/CampoNumero';

const INDISPONIVEL = 'Contas recorrentes ainda não estão disponíveis neste banco.';

/** Gera, ao abrir a tela, os títulos dos próximos 3 meses (o cron faz o mesmo todo dia). */
export function useGerarRecorrentes(tenantId: string | null | undefined) {
  const queryClient = useQueryClient();
  useEffect(() => {
    if (!tenantId) {
      return;
    }
    supabase.rpc('financeiro_gerar_recorrentes' as any).then((r) => {
      if (Number(r?.data) > 0) {
        queryClient.invalidateQueries({ queryKey: ['report'] });
      }
    });
  }, [tenantId, queryClient]);
}

const vazio: RecorrenciaForm = {
  descricao: '',
  valor: '',
  inicio: '',
  fim: '',
  unidade: 'MES',
  intervalo: '1',
  reajuste_pct: '0',
  reajuste_meses: '12',
  fazenda_id: '',
  fornecedor_id: '',
  categoria_id: '',
};

export const RecorrentesPanel: React.FC<{
  isOpen: boolean;
  onClose: () => void;
  readOnly?: boolean;
  tipo?: 'PAGAR' | 'RECEBER';
}> = ({ isOpen, onClose, readOnly, tipo = 'PAGAR' }) => {
  const receber = tipo === 'RECEBER';
  const { activeTenantId, activeFarmId, farms } = useTenantFarm();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();
  /** null = lista; '' = nova; uuid = edição */
  const [editando, setEditando] = useState<string | null>(null);
  const [form, setForm] = useState<RecorrenciaForm>(vazio);
  const [salvando, setSalvando] = useState(false);

  const { data: lista, error } = useQuery({
    queryKey: ['contas-recorrentes', activeTenantId, tipo],
    enabled: isOpen && !!activeTenantId,
    retry: false,
    queryFn: async () => {
      const { data, error: e } = await supabase
        .from('contas_recorrentes' as any)
        .select('*')
        .eq('tenant_id', activeTenantId as string)
        .order('ativo', { ascending: false })
        .order('descricao');
      if (e) {
        throw e;
      }
      return ((data || []) as any[]).filter((r) => (r.tipo ?? 'PAGAR') === tipo);
    },
  });

  const { data: opcoes } = useQuery({
    queryKey: ['contas-recorrentes-opcoes', activeTenantId, tipo],
    enabled: isOpen && !!activeTenantId && editando !== null,
    queryFn: async () => {
      const [p, c] = await Promise.all([
        lerTudo<any>(
          supabase
            .from('parceiros')
            .select('id, nome')
            .eq('tenant_id', activeTenantId as string)
            .eq(receber ? 'is_customer' : 'is_supplier', true)
            .order('nome')
            .order('id')
        ),
        supabase
          .from('categorias_sistema')
          .select('id, nome, tipo_financeiro')
          .eq('tenant_id', activeTenantId as string)
          .eq('modulo', 'financeiro')
          .eq('is_active', true)
          .order('nome'),
      ]);
      return {
        fornecedores: (p.data || []) as { id: string; nome: string }[],
        categorias: ((c.data || []) as any[]).filter(
          (x) => x.tipo_financeiro !== (receber ? 'DESPESA' : 'RECEITA')
        ),
      };
    },
  });

  const campo = (k: keyof RecorrenciaForm) => ({
    value: form[k],
    onChange: (e: { target: { value: string } }) => setForm((f) => ({ ...f, [k]: e.target.value })),
  });

  const abrir = (r?: any) => {
    setEditando(r?.id ?? '');
    setForm(
      r
        ? {
            descricao: r.descricao,
            valor: String(r.valor),
            inicio: r.inicio,
            fim: r.fim || '',
            unidade: r.unidade,
            intervalo: String(r.intervalo),
            reajuste_pct: String(r.reajuste_pct),
            reajuste_meses: String(r.reajuste_meses),
            fazenda_id: r.fazenda_id,
            fornecedor_id: r.fornecedor_id || '',
            categoria_id: r.categoria_id || '',
          }
        : { ...vazio, fazenda_id: activeFarmId || (farms.length === 1 ? farms[0].id : '') }
    );
  };

  const atualizar = () => {
    queryClient.invalidateQueries({ queryKey: ['contas-recorrentes'] });
    queryClient.invalidateQueries({ queryKey: ['report'] });
  };

  const falha = (e: { code?: string; message?: string }) =>
    toast.error(e.code === 'PGRST202' ? INDISPONIVEL : traduzirErroFinanceiro(e));

  const salvar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    const erros = validarRecorrencia(form, getTodayStr(), !editando);
    if (erros.length > 0) {
      toast.error(erros[0]);
      return;
    }
    setSalvando(true);
    const atual = lista?.find((r) => r.id === editando);
    const { data, error: err } = await supabase.rpc(
      'financeiro_salvar_recorrencia' as any,
      {
        p_id: editando || null,
        p_dados: {
          ...form,
          tipo,
          valor: Number(form.valor.replace(',', '.')),
          intervalo: Number(form.intervalo),
          reajuste_pct: Number((form.reajuste_pct || '0').replace(',', '.')),
          reajuste_meses: Number(form.reajuste_meses || 12),
          fim: form.fim || null,
          fornecedor_id: form.fornecedor_id || null,
          categoria_id: form.categoria_id || null,
          metodo_pagamento: atual?.metodo_pagamento ?? null,
          centro_custo: atual?.centro_custo ?? null,
        },
      } as any
    );
    setSalvando(false);
    if (err) {
      falha(err);
      return;
    }
    const geradas = Number((data as any)?.geradas || 0);
    toast.success(
      geradas > 0
        ? concordar(`Salvo. ${geradas} título(s) gerado(s) para os próximos 3 meses.`)
        : 'Salvo.'
    );
    atualizar();
    setEditando(null);
  };

  const encerrar = async (r: any) => {
    const ok = await confirm({
      title: 'Encerrar recorrência',
      description: `"${r.descricao}" não gerará novos títulos. Os já gerados continuam em ${receber ? 'Contas a Receber' : 'Contas a Pagar'}; exclua por lá os que não forem devidos.`,
      confirmText: 'Encerrar',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    const { error: err } = await supabase.rpc(
      'financeiro_encerrar_recorrencia' as any,
      { p_id: r.id } as any
    );
    if (err) {
      falha(err);
      return;
    }
    atualizar();
  };

  const fechar = () => {
    setEditando(null);
    onClose();
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={fechar}
      onCancel={editando === null ? fechar : () => setEditando(null)}
      onSubmit={salvar}
      loading={salvando}
      hideSubmit={editando === null}
      title="Contas recorrentes"
      subtitle="Os títulos são criados com 3 meses de antecedência."
      icon={Repeat}
      submitLabel="Salvar"
    >
      {editando === null ? (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          {!readOnly && !error && (
            <button type="button" className="primary-btn" onClick={() => abrir()}>
              <Plus size={16} /> Nova recorrência
            </button>
          )}
          {error && <p role="alert">{INDISPONIVEL}</p>}
          {lista?.length === 0 && <p>Nenhuma conta recorrente cadastrada.</p>}
          {lista?.map((r) => (
            <div
              key={r.id}
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                gap: 12,
                padding: 12,
                border: '1px solid hsl(var(--border))',
                borderRadius: 12,
                opacity: r.ativo ? 1 : 0.55,
              }}
            >
              <div>
                <strong>{r.descricao}</strong>
                <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
                  {Number(r.valor).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}{' '}
                  · {descreverPeriodo(r.unidade, r.intervalo)} desde {formatDateBR(r.inicio)}
                  {r.fim ? ` até ${formatDateBR(r.fim)}` : ''}
                  {Number(r.reajuste_pct) !== 0
                    ? ` · reajuste de ${Number(r.reajuste_pct).toLocaleString('pt-BR')}% a cada ${r.reajuste_meses} meses`
                    : ''}
                  {r.ativo ? '' : ' · encerrada'}
                </div>
              </div>
              {!readOnly && r.ativo && (
                <div style={{ display: 'flex', gap: 6 }}>
                  <button
                    type="button"
                    className="action-dot edit"
                    title="Editar"
                    onClick={() => abrir(r)}
                  >
                    <Edit3 size={16} />
                  </button>
                  <button
                    type="button"
                    className="action-dot delete"
                    title="Encerrar"
                    onClick={() => encerrar(r)}
                  >
                    <Ban size={16} />
                  </button>
                </div>
              )}
            </div>
          ))}
        </div>
      ) : (
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">Descrição *</label>
            <input className="tauze-input" maxLength={180} {...campo('descricao')} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Valor (R$) *</label>
            <CampoMoeda className="tauze-input" min="0.01" {...campo('valor')} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Fazenda *</label>
            <SearchableSelect
              value={form.fazenda_id}
              onChange={(v: any) => setForm((f) => ({ ...f, fazenda_id: v }))}
              options={farms.map((f) => ({ value: f.id, label: f.name }))}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">{receber ? 'Cliente' : 'Fornecedor'}</label>
            <SearchableSelect
              value={form.fornecedor_id}
              onChange={(v: any) => setForm((f) => ({ ...f, fornecedor_id: v }))}
              options={[
                { value: '', label: 'Não informado' },
                ...(opcoes?.fornecedores || []).map((p) => ({ value: p.id, label: p.nome })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Categoria</label>
            <SearchableSelect
              value={form.categoria_id}
              onChange={(v: any) => setForm((f) => ({ ...f, categoria_id: v }))}
              options={[
                { value: '', label: 'Sem categoria' },
                ...(opcoes?.categorias || []).map((c: any) => ({ value: c.id, label: c.nome })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Primeiro vencimento *</label>
            <DateInput
              className="tauze-input"
              type="date"
              disabled={!!editando}
              {...campo('inicio')}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Repetir a cada</label>
            <div style={{ display: 'flex', gap: 8 }}>
              <CampoNumero
                casas={0}
                className="tauze-input"
                aria-label="Intervalo"
                min={1}
                max={365}
                style={{ width: 80 }}
                disabled={!!editando}
                {...campo('intervalo')}
              />
              <select
                className="tauze-input"
                aria-label="Unidade do intervalo"
                disabled={!!editando}
                {...campo('unidade')}
              >
                <option value="DIA">dias</option>
                <option value="SEMANA">semanas</option>
                <option value="MES">meses</option>
              </select>
            </div>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Até quando (opcional)</label>
            <DateInput className="tauze-input" type="date" {...campo('fim')} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Reajuste (%)</label>
            <CampoNumero className="tauze-input" {...campo('reajuste_pct')} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Aplicar reajuste a cada (meses)</label>
            <CampoNumero
              casas={0}
              className="tauze-input"
              min={1}
              max={60}
              {...campo('reajuste_meses')}
            />
          </div>
          {!!editando && (
            <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
              A alteração vale para os próximos títulos; os já gerados não mudam.
            </p>
          )}
        </div>
      )}
    </SidePanel>
  );
};
