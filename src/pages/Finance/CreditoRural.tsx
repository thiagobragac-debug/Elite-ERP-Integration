import { concordar } from '../../lib/concordar';
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  Plus,
  Landmark,
  Wallet,
  CalendarClock,
  Percent,
  Pencil,
  Undo2,
  Ban,
  CheckCheck,
} from 'lucide-react';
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
import { lerTudo } from '../../utils/supabasePaging';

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
  periodicidade: string;
  carencia_meses: number;
  juros_carencia: string;
  numero_cedula: string | null;
  linha_credito: string | null;
  finalidade: string | null;
  garantias: string | null;
  status: 'ATIVO' | 'LIQUIDADO' | 'CANCELADO';
  conta_bancaria_id: string | null;
}
interface ParcelaResumo {
  financiamento_id: string;
  valor_total: number;
  valor_amortizacao: number | null;
  status: string;
  data_vencimento: string;
  descricao: string | null;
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
const PERIODICIDADES = [
  { value: 'MENSAL', label: 'Mensal' },
  { value: 'TRIMESTRAL', label: 'Trimestral' },
  { value: 'SEMESTRAL', label: 'Semestral' },
  { value: 'ANUAL', label: 'Anual' },
];
const JUROS_CARENCIA = [
  { value: 'CAPITALIZA', label: 'Somados ao saldo devedor (capitalizados)' },
  { value: 'PAGA', label: 'Pagos em parcelas só de juros' },
];
const STATUS_ROTULO: Record<string, { texto: string; cor: string }> = {
  ATIVO: { texto: 'Ativo', cor: '#16a34a' },
  LIQUIDADO: { texto: 'Liquidado', cor: '#2563eb' },
  CANCELADO: { texto: 'Cancelado', cor: '#94a3b8' },
};
const FORM_VAZIO = {
  periodicidade: 'MENSAL',
  carencia: '0',
  jurosCarencia: 'CAPITALIZA',
  cedula: '',
  linha: '',
  finalidade: '',
  garantias: '',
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
  const [cancelando, setCancelando] = useState<Financiamento | null>(null);
  const [desistindo, setDesistindo] = useState<Financiamento | null>(null);
  const [motivo, setMotivo] = useState('');
  const [editando, setEditando] = useState<Financiamento | null>(null);
  const [liquidando, setLiquidando] = useState<Financiamento | null>(null);
  const [liq, setLiq] = useState({ data: '', valor: '', conta: '' });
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
      lerTudo<any>(
        supabase
          .from('contas_pagar')
          .select(
            'financiamento_id, valor_total, valor_amortizacao, status, data_vencimento, descricao'
          )
          .eq('tenant_id', activeTenantId)
          .not('financiamento_id', 'is', null)
          .order('id')
      ),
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
    const ativos = new Set(contratos.filter((c) => c.status === 'ATIVO').map((c) => c.id));
    const abertas = parcelas.filter(
      (x) => x.status === 'PENDENTE' && ativos.has(x.financiamento_id)
    );
    const proxima = abertas.map((x) => x.data_vencimento).sort()[0];
    return {
      saldo: abertas.reduce((s, x) => s + Number(x.valor_total), 0),
      vencidas: abertas.filter((x) => x.data_vencimento < hoje).length,
      proxima,
      contratado: contratos
        .filter((c) => c.status !== 'CANCELADO')
        .reduce((s, x) => s + x.valor, 0),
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
    const carencia = Number(form.carencia || 0);
    if (!(carencia >= 0 && carencia <= 120)) {
      return toast.error('A carência deve ficar entre 0 e 120 meses.');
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
          periodicidade: form.sistema === 'BULLET' ? 'UNICA' : form.periodicidade,
          carencia_meses: carencia,
          juros_carencia: carencia > 0 ? form.jurosCarencia : 'CAPITALIZA',
          numero_cedula: form.cedula,
          linha_credito: form.linha,
          finalidade: form.finalidade,
          garantias: form.garantias,
        },
      });
      if (error) {
        throw error;
      }
      const r = data as { parcelas: number; total_a_pagar: number; juros_totais: number };
      toast.success(
        concordar(
          `Contrato criado: ${r.parcelas} parcela(s) em Contas a Pagar, total ${brl(Number(r.total_a_pagar))} (juros ${brl(Number(r.juros_totais))}).`
        ),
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

  const saldoPrincipal = (c: Financiamento) =>
    parcelas
      .filter((p) => p.financiamento_id === c.id && p.status === 'PENDENTE')
      // parcela paga em parte: valor_total já é o que falta, e o pagamento cobre os juros primeiro
      .reduce(
        (s, p) => s + Math.min(Number(p.valor_amortizacao ?? p.valor_total), Number(p.valor_total)),
        0
      );

  const abrirEdicao = (c: Financiamento) => {
    setForm({
      ...FORM_VAZIO,
      descricao: c.descricao,
      tipo: c.tipo,
      instituicao: c.instituicao || '',
      cedula: c.numero_cedula || '',
      linha: c.linha_credito || '',
      finalidade: c.finalidade || '',
      garantias: c.garantias || '',
    });
    setEditando(c);
  };

  const salvarEdicao = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!editando) {
      return;
    }
    if (!form.descricao.trim()) {
      return toast.error('Informe a descrição do contrato.');
    }
    setSalvando(true);
    try {
      const { error } = await supabase.rpc('financeiro_editar_financiamento', {
        p_id: editando.id,
        p_dados: {
          descricao: form.descricao.trim(),
          tipo: form.tipo,
          instituicao: form.instituicao,
          numero_cedula: form.cedula,
          linha_credito: form.linha,
          finalidade: form.finalidade,
          garantias: form.garantias,
        },
      });
      if (error) {
        throw error;
      }
      toast.success('Contrato atualizado.');
      setEditando(null);
      carregar();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setSalvando(false);
    }
  };

  const cancelarContrato = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!cancelando) {
      return;
    }
    if (motivo.trim().length < 5) {
      return toast.error('Informe o motivo do cancelamento (mínimo 5 caracteres).');
    }
    setSalvando(true);
    const { error } = await supabase.rpc('financeiro_cancelar_financiamento', {
      p_id: cancelando.id,
      p_motivo: motivo.trim(),
    });
    setSalvando(false);
    if (error) {
      return toast.error(traduzirErroFinanceiro(error));
    }
    toast.success('Contrato cancelado.');
    setCancelando(null);
    carregar();
  };

  const abrirLiquidar = (c: Financiamento) => {
    setLiq({
      data: getTodayStr(),
      valor: String(saldoPrincipal(c).toFixed(2)),
      conta: c.conta_bancaria_id || '',
    });
    setLiquidando(c);
  };

  // FIN-04: com alçada, a liquidação espera a aprovação e o pagamento; até lá o contrato segue ativo.
  const liquidacaoPendente = (c: Financiamento) =>
    parcelas.find(
      (p) =>
        p.financiamento_id === c.id &&
        p.status === 'PENDENTE' &&
        p.descricao?.startsWith('Liquidação antecipada')
    );

  const desistirLiquidacao = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!desistindo) {
      return;
    }
    if (motivo.trim().length < 5) {
      return toast.error('Informe o motivo da desistência (mínimo 5 caracteres).');
    }
    setSalvando(true);
    const { error } = await supabase.rpc('financeiro_desistir_liquidacao', {
      p_id: desistindo.id,
      p_motivo: motivo.trim(),
    });
    setSalvando(false);
    if (error) {
      return toast.error(traduzirErroFinanceiro(error));
    }
    toast.success('Liquidação desfeita. As parcelas do contrato voltaram a ficar em aberto.');
    setDesistindo(null);
    carregar();
  };

  const liquidar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!liquidando) {
      return;
    }
    const valor = Number(liq.valor.replace(',', '.'));
    if (!(valor > 0) || !liq.data || !liq.conta) {
      return toast.error('Informe a data, o valor negociado e a conta do pagamento.');
    }
    setSalvando(true);
    try {
      const { data, error } = await supabase.rpc('financeiro_liquidar_financiamento', {
        p_id: liquidando.id,
        p_data: liq.data,
        p_valor: valor,
        p_conta: liq.conta,
      });
      if (error) {
        throw error;
      }
      const r = data as {
        parcelas_canceladas: number;
        juros: number;
        aguarda_aprovacao?: boolean;
      };
      if (r.aguarda_aprovacao) {
        toast(
          `A liquidação de ${brl(valor)} foi lançada em Contas a Pagar e aguarda aprovação. O contrato fica liquidado quando ela for paga.`,
          { icon: 'ℹ️', duration: 9000 }
        );
      } else {
        toast.success(
          concordar(
            `Contrato liquidado: ${r.parcelas_canceladas} parcela(s) em aberto canceladas e ${brl(valor)} baixados (juros ${brl(Number(r.juros))}).`
          ),
          { duration: 7000 }
        );
      }
      setLiquidando(null);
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
            {c.numero_cedula ? ` · cédula ${c.numero_cedula}` : ''}
          </div>
          {c.garantias && (
            <div style={{ fontSize: 10, color: '#94a3b8' }}>Garantias: {c.garantias}</div>
          )}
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
      accessor: (c: Financiamento) => (
        <div>
          {`${Number(c.taxa_juros_ano).toLocaleString('pt-BR')}% a.a. · ${c.sistema}`}
          <div style={{ fontSize: 10, color: '#94a3b8' }}>
            {PERIODICIDADES.find((p) => p.value === c.periodicidade)?.label || 'Parcela única'}
            {c.carencia_meses > 0
              ? ` · carência ${c.carencia_meses} m (${c.juros_carencia === 'PAGA' ? 'juros pagos' : 'juros capitalizados'})`
              : ''}
          </div>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Situação',
      accessor: (c: Financiamento) => (
        <div>
          <b style={{ color: STATUS_ROTULO[c.status]?.cor }}>{STATUS_ROTULO[c.status]?.texto}</b>
          {c.status === 'ATIVO' && liquidacaoPendente(c) && (
            <div style={{ fontSize: 10, color: '#b45309' }}>
              liquidação de {brl(Number(liquidacaoPendente(c)?.valor_total))} aguardando aprovação e
              pagamento
            </div>
          )}
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Parcelas pagas',
      accessor: (c: Financiamento) => {
        // o título da liquidação antecipada não é uma parcela do contrato
        const ps = parcelas.filter(
          (p) => p.financiamento_id === c.id && !p.descricao?.startsWith('Liquidação antecipada')
        );
        const pagas = ps.filter((p) => p.status === 'PAGO').length;
        return `${pagas}/${ps.length || c.num_parcelas}`;
      },
      align: 'center' as const,
    },
    {
      header: 'Saldo a pagar',
      accessor: (c: Financiamento) => {
        const abertas = parcelas.filter(
          (p) => p.financiamento_id === c.id && p.status === 'PENDENTE'
        );
        return (
          <div>
            {brl(abertas.reduce((s, p) => s + Number(p.valor_total), 0))}
            <div style={{ fontSize: 10, color: '#94a3b8' }}>
              saldo devedor (principal) {brl(saldoPrincipal(c))}
            </div>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Vencimentos',
      accessor: (c: Financiamento) => `${formatDateBR(c.primeiro_vencimento)} em diante`,
      align: 'center' as const,
    },
  ];

  const set = (k: keyof typeof FORM_VAZIO, v: string) => setForm((f) => ({ ...f, [k]: v }));

  const camposDoContrato = (
    <div className="tauze-input-grid grid-col-2" style={{ marginTop: 14 }}>
      <div className="tauze-field-group">
        <label className="tauze-label">Nº da cédula / contrato</label>
        <input
          className="tauze-input"
          value={form.cedula}
          maxLength={60}
          onChange={(e) => set('cedula', e.target.value)}
        />
      </div>
      <div className="tauze-field-group">
        <label className="tauze-label">Linha de crédito</label>
        <input
          className="tauze-input"
          value={form.linha}
          placeholder="Ex: Pronamp, Moderfrota, FCO"
          onChange={(e) => set('linha', e.target.value)}
        />
      </div>
      <div className="tauze-field-group">
        <label className="tauze-label">Finalidade</label>
        <input
          className="tauze-input"
          value={form.finalidade}
          placeholder="Ex: Custeio da safra, compra de máquinas"
          onChange={(e) => set('finalidade', e.target.value)}
        />
      </div>
      <div className="tauze-field-group">
        <label className="tauze-label">Garantias</label>
        <input
          className="tauze-input"
          value={form.garantias}
          placeholder="Ex: Penhor do rebanho, hipoteca da matrícula 123"
          onChange={(e) => set('garantias', e.target.value)}
        />
      </div>
    </div>
  );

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
            <CalendarClock size={18} /> Ver contas a pagar
          </button>
          {can('financeiro', 'write') && (
            <button className="primary-btn" onClick={abrirNovo}>
              <Plus size={18} /> Novo financiamento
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
          change={concordar(`${contratos.length} contrato(s)`)}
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
          change={
            resumo.vencidas ? concordar(`${resumo.vencidas} parcela(s) vencida(s)`) : 'Nada vencido'
          }
          periodLabel="Vencimento"
        />
        <TauzeStatCard
          label="Juros contratados"
          value={
            contratos.some((c) => c.status !== 'CANCELADO' && c.total_a_pagar)
              ? brl(
                  contratos
                    .filter((c) => c.status !== 'CANCELADO')
                    .reduce((s, c) => s + (Number(c.total_a_pagar || 0) - c.valor), 0)
                )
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
          actions={(c: Financiamento) =>
            can('financeiro', 'write') && c.status !== 'CANCELADO' ? (
              <div style={{ display: 'flex', gap: 6, justifyContent: 'flex-end' }}>
                <button
                  className="glass-btn secondary"
                  title="Editar dados do contrato"
                  onClick={() => abrirEdicao(c)}
                >
                  <Pencil size={14} />
                </button>
                {c.status === 'ATIVO' && liquidacaoPendente(c) && (
                  <button
                    className="glass-btn secondary"
                    title="Desistir da liquidação"
                    aria-label="Desistir da liquidação"
                    onClick={() => {
                      setMotivo('');
                      setDesistindo(c);
                    }}
                  >
                    <Undo2 size={14} />
                  </button>
                )}
                {c.status === 'ATIVO' && !liquidacaoPendente(c) && (
                  <>
                    <button
                      className="glass-btn secondary"
                      title="Liquidar antes do prazo"
                      onClick={() => abrirLiquidar(c)}
                    >
                      <CheckCheck size={14} />
                    </button>
                    <button
                      className="glass-btn secondary"
                      title="Cancelar contrato"
                      onClick={() => {
                        setMotivo('');
                        setCancelando(c);
                      }}
                    >
                      <Ban size={14} />
                    </button>
                  </>
                )}
              </div>
            ) : null
          }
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
            {form.sistema !== 'BULLET' && (
              <div className="tauze-field-group">
                <label className="tauze-label">Periodicidade das parcelas *</label>
                <SearchableSelect
                  value={form.periodicidade}
                  onChange={(v: string) => set('periodicidade', v)}
                  options={PERIODICIDADES}
                />
              </div>
            )}
            <div className="tauze-field-group">
              <label className="tauze-label">Carência (meses)</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                max="120"
                value={form.carencia}
                onChange={(e) => set('carencia', e.target.value)}
              />
            </div>
            {Number(form.carencia) > 0 && form.sistema !== 'BULLET' && (
              <div className="tauze-field-group">
                <label className="tauze-label">Juros durante a carência</label>
                <SearchableSelect
                  value={form.jurosCarencia}
                  onChange={(v: string) => set('jurosCarencia', v)}
                  options={JUROS_CARENCIA}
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
          {camposDoContrato}
          <p style={{ margin: '14px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
            Os juros do período entre a contratação e o primeiro vencimento (carência) são somados
            ao saldo devedor. Confira o total com a planilha do banco: tarifas, seguro e IOF não
            estão incluídos.
          </p>
        </section>
      </SidePanel>

      <SidePanel
        size="large"
        isOpen={!!editando}
        onClose={() => setEditando(null)}
        onSubmit={salvarEdicao}
        title="Editar contrato"
        subtitle="Valor, taxa, prazo e datas não se alteram: cancele e contrate de novo"
        icon={Pencil}
        loading={salvando}
        submitLabel="Salvar"
      >
        <section className="tauze-form-section">
          <div className="tauze-field-group">
            <label className="tauze-label">Descrição do contrato *</label>
            <input
              className="tauze-input"
              value={form.descricao}
              maxLength={150}
              onChange={(e) => set('descricao', e.target.value)}
            />
          </div>
          <div className="tauze-input-grid grid-col-2" style={{ marginTop: 14 }}>
            <div className="tauze-field-group">
              <label className="tauze-label">Tipo</label>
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
                onChange={(e) => set('instituicao', e.target.value)}
              />
            </div>
          </div>
          {camposDoContrato}
        </section>
      </SidePanel>

      <SidePanel
        size="large"
        isOpen={!!cancelando}
        onClose={() => setCancelando(null)}
        onSubmit={cancelarContrato}
        title="Cancelar contrato"
        subtitle={cancelando?.descricao}
        icon={Ban}
        loading={salvando}
        submitLabel="Cancelar contrato"
      >
        <section className="tauze-form-section">
          <p style={{ margin: '0 0 14px', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            As parcelas em aberto são canceladas e a liberação do crédito sai do extrato da conta.
            Só é possível se nenhuma parcela foi paga. Para corrigir um contrato digitado errado:
            cancele e contrate de novo.
          </p>
          <div className="tauze-field-group">
            <label className="tauze-label">Motivo do cancelamento *</label>
            <input
              className="tauze-input"
              value={motivo}
              maxLength={200}
              onChange={(e) => setMotivo(e.target.value)}
            />
          </div>
        </section>
      </SidePanel>

      <SidePanel
        size="large"
        isOpen={!!desistindo}
        onClose={() => setDesistindo(null)}
        onSubmit={desistirLiquidacao}
        title="Desistir da liquidação"
        subtitle={desistindo?.descricao}
        icon={Undo2}
        loading={salvando}
        submitLabel="Desistir da liquidação"
      >
        <section className="tauze-form-section">
          <p style={{ margin: '0 0 14px', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            O lançamento da liquidação é cancelado e as parcelas do contrato voltam a ficar em
            aberto, com os vencimentos que tinham.
          </p>
          <div className="tauze-field-group">
            <label className="tauze-label">Motivo da desistência *</label>
            <input
              className="tauze-input"
              value={motivo}
              maxLength={200}
              onChange={(e) => setMotivo(e.target.value)}
            />
          </div>
        </section>
      </SidePanel>

      <SidePanel
        size="large"
        isOpen={!!liquidando}
        onClose={() => setLiquidando(null)}
        onSubmit={liquidar}
        title="Liquidar antes do prazo"
        subtitle={liquidando?.descricao}
        icon={CheckCheck}
        loading={salvando}
        submitLabel="Liquidar contrato"
      >
        <section className="tauze-form-section">
          <p style={{ margin: '0 0 14px', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            As parcelas em aberto são canceladas e o valor negociado com o banco é baixado na conta
            escolhida. O que cobre o saldo devedor (
            {liquidando ? brl(saldoPrincipal(liquidando)) : ''}) é amortização; o que passar disso é
            juro.
          </p>
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label">Data do pagamento *</label>
              <DateInput
                className="tauze-input"
                type="date"
                value={liq.data}
                onChange={(e) => setLiq((l) => ({ ...l, data: e.target.value }))}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Valor negociado (R$) *</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.01"
                value={liq.valor}
                onChange={(e) => setLiq((l) => ({ ...l, valor: e.target.value }))}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Conta de onde sai o pagamento *</label>
              <SearchableSelect
                value={liq.conta}
                onChange={(v: string) => setLiq((l) => ({ ...l, conta: v }))}
                options={contas.map((c) => ({ value: c.id, label: c.descricao || c.banco }))}
              />
            </div>
          </div>
        </section>
      </SidePanel>
    </div>
  );
};
