import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { Plus, Landmark, Wallet, CalendarClock, Percent } from 'lucide-react';
import toast from 'react-hot-toast';
import { useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { SidePanel } from '../../components/Layout/SidePanel';
import { SearchableSelect } from '../../components/Forms/SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { traduzirErroFinanceiro } from './titulos';

interface Financiamento {
  id: string;
  descricao: string;
  tipo: string;
  instituicao: string | null;
  valor: number;
  taxa_juros_ano: number;
  sistema: string;
  data_contratacao: string;
  primeiro_vencimento: string;
  num_parcelas: number;
  total_a_pagar: number | null;
}
interface ParcelaResumo {
  financiamento_id: string;
  valor_total: number;
  status: string;
  data_vencimento: string;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const TIPOS = [
  { value: 'CUSTEIO', label: 'Custeio agrícola/pecuário' },
  { value: 'INVESTIMENTO', label: 'Investimento (máquinas, benfeitorias, gado)' },
  { value: 'CPR', label: 'CPR (cédula de produto rural)' },
  { value: 'OUTRO', label: 'Outro' },
];
const SISTEMAS = [
  { value: 'SAC', label: 'SAC — amortização constante (parcelas decrescentes)' },
  { value: 'PRICE', label: 'Price — parcelas iguais' },
  { value: 'BULLET', label: 'Parcela única no vencimento (principal + juros)' },
];
const FORM_VAZIO = {
  descricao: '',
  tipo: 'CUSTEIO',
  instituicao: '',
  valor: '',
  taxa: '',
  sistema: 'SAC',
  parcelas: '4',
  contratacao: '',
  primeiroVenc: '',
  conta: '',
  fazenda: '',
};

/** Crédito rural: contrato + parcelas geradas em contas a pagar (SAC, Price ou parcela única). */
export const CreditoRural: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { activeFarmId } = useFarmFilter();
  const navigate = useNavigate();
  const { can } = usePermissions();
  const [contratos, setContratos] = useState<Financiamento[]>([]);
  const [parcelas, setParcelas] = useState<ParcelaResumo[]>([]);
  const [contas, setContas] = useState<{ id: string; banco: string; descricao: string | null }[]>(
    []
  );
  const [fazendas, setFazendas] = useState<{ id: string; nome: string }[]>([]);
  const [loading, setLoading] = useState(true);
  const [aberto, setAberto] = useState(false);
  const [form, setForm] = useState(FORM_VAZIO);
  const [salvando, setSalvando] = useState(false);

  const carregar = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    setLoading(true);
    const [f, p, c, fz] = await Promise.all([
      supabase
        .from('financiamentos')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false }),
      supabase
        .from('contas_pagar')
        .select('financiamento_id, valor_total, status, data_vencimento')
        .eq('tenant_id', activeTenantId)
        .not('financiamento_id', 'is', null)
        .limit(5000),
      supabase
        .from('contas_bancarias')
        .select('id, banco, descricao')
        .eq('tenant_id', activeTenantId)
        .order('banco'),
      supabase.from('fazendas').select('id, nome').eq('tenant_id', activeTenantId).order('nome'),
    ]);
    setContratos(
      ((f.data as unknown as Financiamento[]) || []).map((x) => ({ ...x, valor: Number(x.valor) }))
    );
    setParcelas((p.data as ParcelaResumo[]) || []);
    setContas((c.data as any[]) || []);
    setFazendas((fz.data as any[]) || []);
    setLoading(false);
  }, [activeTenantId]);

  useEffect(() => {
    queueMicrotask(() => carregar());
  }, [carregar]);

  const resumo = useMemo(() => {
    const hoje = getTodayStr();
    const abertas = parcelas.filter((x) => x.status === 'PENDENTE');
    const proxima = abertas.map((x) => x.data_vencimento).sort()[0];
    return {
      saldo: abertas.reduce((s, x) => s + Number(x.valor_total), 0),
      vencidas: abertas.filter((x) => x.data_vencimento < hoje).length,
      proxima,
      contratado: contratos.reduce((s, x) => s + x.valor, 0),
    };
  }, [parcelas, contratos]);

  const abrirNovo = () => {
    setForm({
      ...FORM_VAZIO,
      contratacao: getTodayStr(),
      fazenda: activeFarmId || fazendas[0]?.id || '',
    });
    setAberto(true);
  };

  const contratar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    const valor = Number(form.valor.replace(',', '.'));
    const taxa = Number(form.taxa.replace(',', '.'));
    const n = Number(form.parcelas);
    if (!form.descricao.trim()) {
      return toast.error('Informe a descrição do contrato.');
    }
    if (!(valor > 0)) {
      return toast.error('Informe o valor financiado.');
    }
    if (!(taxa >= 0) || form.taxa === '') {
      return toast.error('Informe a taxa de juros ao ano (use 0 se não houver).');
    }
    if (form.sistema !== 'BULLET' && !(n >= 1 && n <= 240)) {
      return toast.error('Informe de 1 a 240 parcelas.');
    }
    if (!form.contratacao || !form.primeiroVenc) {
      return toast.error('Informe a data de contratação e o primeiro vencimento.');
    }
    if (form.primeiroVenc <= form.contratacao) {
      return toast.error(
        'O primeiro vencimento deve ser depois da contratação (considere a carência).'
      );
    }
    if (!form.fazenda) {
      return toast.error('Selecione a fazenda do contrato.');
    }
    setSalvando(true);
    try {
      const { data, error } = await supabase.rpc('financeiro_contratar_financiamento', {
        p_dados: {
          descricao: form.descricao.trim(),
          tipo: form.tipo,
          instituicao: form.instituicao,
          valor,
          taxa_juros_ano: taxa,
          sistema: form.sistema,
          num_parcelas: n,
          data_contratacao: form.contratacao,
          primeiro_vencimento: form.primeiroVenc,
          conta_bancaria_id: form.conta || null,
          fazenda_id: form.fazenda,
        },
      });
      if (error) {
        throw error;
      }
      const r = data as { parcelas: number; total_a_pagar: number; juros_totais: number };
      toast.success(
        `Contrato criado: ${r.parcelas} parcela(s) em Contas a Pagar, total ${brl(Number(r.total_a_pagar))} (juros ${brl(Number(r.juros_totais))}).`,
        { duration: 7000 }
      );
      setAberto(false);
      carregar();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setSalvando(false);
    }
  };

  const colunas = [
    {
      header: 'Contrato',
      accessor: (c: Financiamento) => (
        <div style={{ textAlign: 'left' }}>
          <div style={{ fontWeight: 700, fontSize: 12 }}>{c.descricao}</div>
          <div style={{ fontSize: 10, color: '#94a3b8' }}>
            {TIPOS.find((t) => t.value === c.tipo)?.label.split(' (')[0]} ·{' '}
            {c.instituicao || 'instituição não informada'}
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Valor',
      accessor: (c: Financiamento) => <b>{brl(c.valor)}</b>,
      align: 'center' as const,
    },
    {
      header: 'Taxa / sistema',
      accessor: (c: Financiamento) =>
        `${Number(c.taxa_juros_ano).toLocaleString('pt-BR')}% a.a. · ${c.sistema}`,
      align: 'center' as const,
    },
    {
      header: 'Parcelas pagas',
      accessor: (c: Financiamento) => {
        const ps = parcelas.filter((p) => p.financiamento_id === c.id);
        const pagas = ps.filter((p) => p.status === 'PAGO').length;
        return `${pagas}/${ps.length || c.num_parcelas}`;
      },
      align: 'center' as const,
    },
    {
      header: 'Saldo a pagar',
      accessor: (c: Financiamento) =>
        brl(
          parcelas
            .filter((p) => p.financiamento_id === c.id && p.status === 'PENDENTE')
            .reduce((s, p) => s + Number(p.valor_total), 0)
        ),
      align: 'center' as const,
    },
    {
      header: 'Vencimentos',
      accessor: (c: Financiamento) => `${formatDateBR(c.primeiro_vencimento)} em diante`,
      align: 'center' as const,
    },
  ];

  const set = (k: keyof typeof FORM_VAZIO, v: string) => setForm((f) => ({ ...f, [k]: v }));

  return (
    <div className="payable-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro', href: '/financeiro/intelligence' },
              { label: 'Crédito Rural' },
            ]}
          />
          <h1 className="page-title">Crédito Rural</h1>
          <p className="page-subtitle">
            Custeio, investimento e CPR: o contrato gera as parcelas, com juros, direto em Contas a
            Pagar.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={() => navigate('/financeiro/pagar')}>
            <CalendarClock size={18} /> VER CONTAS A PAGAR
          </button>
          {can('financeiro', 'write') && (
            <button className="primary-btn" onClick={abrirNovo}>
              <Plus size={18} /> NOVO FINANCIAMENTO
            </button>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        <TauzeStatCard
          label="Total contratado"
          value={resumo.contratado ? brl(resumo.contratado) : '---'}
          icon={Landmark}
          color="#7c3aed"
          progress={100}
          change={`${contratos.length} contrato(s)`}
          periodLabel="Todos os contratos"
        />
        <TauzeStatCard
          label="Saldo a pagar"
          value={resumo.saldo ? brl(resumo.saldo) : '---'}
          icon={Wallet}
          color="#ef4444"
          progress={100}
          change="Parcelas em aberto (com juros)"
          periodLabel="Hoje"
        />
        <TauzeStatCard
          label="Próxima parcela"
          value={resumo.proxima ? formatDateBR(resumo.proxima) : '---'}
          icon={CalendarClock}
          color="#f59e0b"
          progress={0}
          change={resumo.vencidas ? `${resumo.vencidas} parcela(s) vencida(s)` : 'Nada vencido'}
          periodLabel="Vencimento"
        />
        <TauzeStatCard
          label="Juros contratados"
          value={
            contratos.some((c) => c.total_a_pagar)
              ? brl(contratos.reduce((s, c) => s + (Number(c.total_a_pagar || 0) - c.valor), 0))
              : '---'
          }
          icon={Percent}
          color="#3b82f6"
          progress={0}
          change="Total a pagar − valor recebido"
          periodLabel="Custo do crédito"
        />
      </div>

      <div className="management-content">
        <ModernTable
          emptyState={
            <EmptyState
              title="Nenhum financiamento cadastrado"
              description="Cadastre o contrato do banco para as parcelas entrarem no fluxo de caixa e nos vencimentos."
              actionLabel="Novo financiamento"
              onAction={abrirNovo}
              icon={Landmark}
            />
          }
          data={contratos}
          columns={colunas}
          loading={loading}
          hideHeader={true}
        />
      </div>

      <SidePanel
        size="large"
        isOpen={aberto}
        onClose={() => setAberto(false)}
        onSubmit={contratar}
        title="Novo financiamento"
        subtitle="As parcelas serão criadas em Contas a Pagar"
        icon={Landmark}
        loading={salvando}
        submitLabel="Contratar e gerar parcelas"
      >
        <section className="tauze-form-section">
          <div className="tauze-field-group">
            <label className="tauze-label">Descrição do contrato *</label>
            <input
              className="tauze-input"
              value={form.descricao}
              maxLength={150}
              placeholder="Ex: Custeio safra 26/27 — Banco do Brasil"
              onChange={(e) => set('descricao', e.target.value)}
            />
          </div>
          <div className="tauze-input-grid grid-col-2" style={{ marginTop: 14 }}>
            <div className="tauze-field-group">
              <label className="tauze-label">Tipo *</label>
              <SearchableSelect
                value={form.tipo}
                onChange={(v: string) => set('tipo', v)}
                options={TIPOS}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Instituição</label>
              <input
                className="tauze-input"
                value={form.instituicao}
                placeholder="Ex: Banco do Brasil, Sicredi"
                onChange={(e) => set('instituicao', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Valor financiado (R$) *</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.01"
                value={form.valor}
                onChange={(e) => set('valor', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Taxa de juros (% ao ano) *</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.01"
                value={form.taxa}
                placeholder="Ex: 12"
                onChange={(e) => set('taxa', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Sistema de pagamento *</label>
              <SearchableSelect
                value={form.sistema}
                onChange={(v: string) => set('sistema', v)}
                options={SISTEMAS}
              />
            </div>
            {form.sistema !== 'BULLET' && (
              <div className="tauze-field-group">
                <label className="tauze-label">Nº de parcelas mensais *</label>
                <input
                  className="tauze-input"
                  type="number"
                  min="1"
                  max="240"
                  value={form.parcelas}
                  onChange={(e) => set('parcelas', e.target.value)}
                />
              </div>
            )}
            <div className="tauze-field-group">
              <label className="tauze-label">Data da contratação *</label>
              <DateInput
                className="tauze-input"
                type="date"
                value={form.contratacao}
                onChange={(e) => set('contratacao', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Primeiro vencimento * (já considera a carência)</label>
              <DateInput
                className="tauze-input"
                type="date"
                value={form.primeiroVenc}
                onChange={(e) => set('primeiroVenc', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Fazenda *</label>
              <SearchableSelect
                value={form.fazenda}
                onChange={(v: string) => set('fazenda', v)}
                options={fazendas.map((f) => ({ value: f.id, label: f.nome }))}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Conta onde o crédito foi liberado</label>
              <SearchableSelect
                value={form.conta}
                onChange={(v: string) => set('conta', v)}
                options={[
                  { value: '', label: 'Não registrar a liberação no extrato' },
                  ...contas.map((c) => ({ value: c.id, label: c.descricao || c.banco })),
                ]}
              />
            </div>
          </div>
          <p style={{ margin: '14px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
            Os juros do período entre a contratação e o primeiro vencimento (carência) são somados
            ao saldo devedor. Confira o total com a planilha do banco: tarifas, seguro e IOF não
            estão incluídos.
          </p>
        </section>
      </SidePanel>
    </div>
  );
};
