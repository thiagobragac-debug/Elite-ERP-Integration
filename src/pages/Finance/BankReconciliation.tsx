import { concordar } from '../../lib/concordar';
import React, { useState, useEffect, useMemo, useCallback } from 'react';
import {
  RefreshCw,
  Upload,
  CheckCircle2,
  AlertCircle,
  Zap,
  Ban,
  Undo2,
  Link2,
  Search,
  FileText,
  Wallet,
} from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { SearchableSelect } from '../../components/Forms/SearchableSelect';
import { formatDateBR } from '../../utils/date';
import {
  lerExtrato,
  pontuar,
  casarComMovimentos,
  type MovimentoLivre,
  type TituloAberto,
} from './extratoParser';
import { traduzirErroFinanceiro } from './titulos';
import {
  ConciliarLinhaPanel,
  LancarDiretoPanel,
  IgnorarLinhaPanel,
  type LinhaConciliacao,
} from './components/ConciliacaoPanels';
import { lerTudo } from '../../utils/supabasePaging';

interface Linha extends LinhaConciliacao {
  conta_bancaria_id: string;
  arquivo: string | null;
  observacao: string | null;
  titulo_id: string | null;
  titulo_criado: boolean;
  movimento_id?: string | null;
}

interface Conta {
  id: string;
  banco: string;
  descricao: string | null;
  saldo_atual: number;
}

type Aba = 'PENDENTE' | 'CONCILIADA' | 'IGNORADA';

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const SUGESTAO_MINIMA = 60;

/**
 * Conciliação bancária: o extrato (OFX/CSV) é importado, cada lançamento é casado com um título em
 * aberto (a baixa entra no razão da conta), lançado direto (tarifas, rendimentos) ou ignorado.
 */
export const BankReconciliation: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { activeFarmId } = useFarmFilter();
  const { can } = usePermissions();
  const canWrite = can('financeiro', 'write');

  const [contas, setContas] = useState<Conta[]>([]);
  const [contaId, setContaId] = useState('');
  const [linhas, setLinhas] = useState<Linha[]>([]);
  const [titulos, setTitulos] = useState<TituloAberto[]>([]);
  // Movimentos da conta já lançados no sistema que ainda não casaram com nenhuma linha do extrato.
  const [movimentos, setMovimentos] = useState<MovimentoLivre[]>([]);
  const [confronto, setConfronto] = useState<{
    data: string;
    saldo_extrato: number;
    saldo_sistema: number;
    diferenca: number;
  } | null>(null);
  const [categorias, setCategorias] = useState<
    { id: string; nome: string; tipo_financeiro?: string | null }[]
  >([]);
  const [fazendas, setFazendas] = useState<{ id: string; nome: string }[]>([]);
  const [loading, setLoading] = useState(true);
  const [importando, setImportando] = useState(false);
  const [aba, setAba] = useState<Aba>('PENDENTE');
  const [busca, setBusca] = useState('');

  const [conciliar, setConciliar] = useState<Linha | null>(null);
  const [lancar, setLancar] = useState<Linha | null>(null);
  const [ignorar, setIgnorar] = useState<Linha | null>(null);

  const chaveConta = `fin_conciliacao_conta_${activeTenantId}`;

  // ------------------------------------------------------------ carga
  const carregarBase = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    const [cts, cats, faz] = await Promise.all([
      supabase
        .from('contas_bancarias')
        .select('id, banco, descricao, saldo_atual')
        .eq('tenant_id', activeTenantId)
        .order('banco'),
      supabase
        .from('categorias_sistema')
        .select('id, nome, tipo_financeiro')
        .eq('tenant_id', activeTenantId)
        .eq('modulo', 'financeiro')
        .eq('is_active', true)
        .order('nome'),
      supabase.from('fazendas').select('id, nome').eq('tenant_id', activeTenantId).order('nome'),
    ]);
    const lista = (cts.data as Conta[]) || [];
    setContas(lista);
    setCategorias(
      (cats.data as { id: string; nome: string; tipo_financeiro?: string | null }[]) || []
    );
    setFazendas((faz.data as { id: string; nome: string }[]) || []);
    setContaId((atual) => {
      const salva = localStorage.getItem(chaveConta);
      return (
        lista.find((c) => c.id === atual)?.id ||
        lista.find((c) => c.id === salva)?.id ||
        lista[0]?.id ||
        ''
      );
    });
  }, [activeTenantId, chaveConta]);

  const carregarLinhas = useCallback(async () => {
    if (!activeTenantId || !contaId) {
      setLinhas([]);
      setTitulos([]);
      setMovimentos([]);
      setLoading(false);
      return;
    }
    setLoading(true);
    try {
      const [ln, pagar, receber] = await Promise.all([
        supabase
          .from('extrato_linhas')
          .select(
            'id, conta_bancaria_id, data, descricao, valor, status, arquivo, observacao, titulo_id, titulo_criado, movimento_id'
          )
          .eq('tenant_id', activeTenantId)
          .eq('conta_bancaria_id', contaId)
          .order('data', { ascending: false })
          .order('created_at', { ascending: false })
          .limit(1500),
        lerTudo<any>(
          supabase
            .from('contas_pagar')
            .select('id, descricao, valor_total, data_vencimento, parceiros(nome)')
            .eq('tenant_id', activeTenantId)
            .eq('status', 'PENDENTE')
            .order('data_vencimento', { ascending: true })
            .order('id')
        ),
        lerTudo<any>(
          supabase
            .from('contas_receber')
            .select('id, descricao, valor_total, data_vencimento, parceiros(nome)')
            .eq('tenant_id', activeTenantId)
            .eq('status', 'PENDENTE')
            .order('data_vencimento', { ascending: true })
            .order('id')
        ),
      ]);
      if (ln.error) {
        throw ln.error;
      }
      const linhasLidas = ((ln.data as unknown as Linha[]) || []).map((l) => ({
        ...l,
        valor: Number(l.valor),
      }));
      setLinhas(linhasLidas);

      // FIN-06: movimentos já lançados (Liquidar, transferência, ajuste) de 10 dias antes da linha mais antiga
      // pendente até hoje, sem estorno e sem linha do extrato.
      const pendentesDatas = linhasLidas.filter((l) => l.status === 'PENDENTE').map((l) => l.data);
      if (pendentesDatas.length > 0) {
        const desde = new Date(`${pendentesDatas.reduce((a, b) => (a < b ? a : b))}T12:00:00`);
        desde.setDate(desde.getDate() - 10);
        const { data: movs } = await lerTudo<any>(
          supabase
            .from('movimentos_bancarios')
            .select('id, data, tipo, valor, descricao, origem, estorno_de')
            .eq('tenant_id', activeTenantId)
            .eq('conta_bancaria_id', contaId)
            .gte('data', desde.toISOString().slice(0, 10))
            .order('id')
        );
        const lista = (movs as any[]) || [];
        const estornados = new Set(lista.filter((m) => m.estorno_de).map((m) => m.estorno_de));
        const jaCasados = new Set(
          linhasLidas.filter((l) => l.movimento_id).map((l) => l.movimento_id)
        );
        setMovimentos(
          lista
            .filter(
              (m) =>
                !['ESTORNO', 'SALDO_INICIAL'].includes(m.origem) &&
                !m.estorno_de &&
                !estornados.has(m.id) &&
                !jaCasados.has(m.id)
            )
            .map((m) => ({
              id: m.id,
              data: m.data,
              tipo: m.tipo,
              valor: Number(m.valor),
              descricao: m.descricao,
            }))
        );
      } else {
        setMovimentos([]);
      }
      const mapear = (rows: any[] | null, tipo: 'PAGAR' | 'RECEBER'): TituloAberto[] =>
        (rows || []).map((r) => ({
          id: r.id,
          tipo,
          descricao: r.descricao,
          valor_total: Number(r.valor_total),
          data_vencimento: r.data_vencimento,
          parceiro: r.parceiros?.nome || null,
        }));
      setTitulos([
        ...mapear(pagar.data as any[], 'PAGAR'),
        ...mapear(receber.data as any[], 'RECEBER'),
      ]);
    } catch (err) {
      console.error('[Conciliação] Erro ao carregar:', err);
      toast.error('Não foi possível carregar o extrato. Tente sincronizar de novo.');
    } finally {
      setLoading(false);
    }
  }, [activeTenantId, contaId]);

  useEffect(() => {
    queueMicrotask(() => carregarBase());
  }, [carregarBase]);

  useEffect(() => {
    if (contaId) {
      localStorage.setItem(chaveConta, contaId);
    }
    queueMicrotask(() => carregarLinhas());
  }, [contaId, carregarLinhas, chaveConta]);

  const aposMudanca = () => {
    carregarLinhas();
    carregarBase(); // o saldo da conta mudou
  };

  // ------------------------------------------------------------ importação
  const importar = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const arquivo = e.target.files?.[0];
    e.target.value = '';
    if (!arquivo) {
      return;
    }
    if (!contaId) {
      toast.error('Cadastre e selecione a conta bancária do extrato antes de importar.');
      return;
    }
    if (arquivo.size > 5 * 1024 * 1024) {
      toast.error('Arquivo grande demais (máximo 5 MB).');
      return;
    }
    setImportando(true);
    try {
      const texto = await arquivo.text();
      const lido = lerExtrato(arquivo.name, texto);
      if (lido.linhas.length === 0) {
        toast.error(
          'Não encontrei lançamentos neste arquivo. Use um extrato OFX ou CSV com data, descrição e valor.'
        );
        return;
      }
      const { data, error } = await supabase.rpc('financeiro_importar_extrato', {
        p_conta_id: contaId,
        p_arquivo: arquivo.name,
        p_linhas: lido.linhas,
      });
      if (error) {
        throw error;
      }
      const novas = Number((data as any)?.inseridas || 0);
      const repetidas = lido.linhas.length - novas;
      toast.success(
        concordar(
          `${novas} lançamento(s) importado(s)${
            repetidas > 0 ? `; ${repetidas} já estava(m) importado(s).` : '.'
          }${lido.ignoradas > 0 ? ` ${lido.ignoradas} linha(s) do arquivo foram ignoradas por falta de data ou valor.` : ''}`
        )
      );
      // O OFX traz o saldo final: guarda para conferir com o saldo do sistema na mesma data.
      if (lido.saldoFinal) {
        const { error: eSaldo } = await supabase.rpc('financeiro_extrato_saldo_gravar', {
          p_conta_id: contaId,
          p_data: lido.saldoFinal.data,
          p_saldo: lido.saldoFinal.valor,
          p_arquivo: arquivo.name,
        });
        if (eSaldo) {
          console.error('[Conciliação] Saldo do extrato não gravado:', eSaldo);
        }
      }
      setAba('PENDENTE');
      await carregarLinhas();
      await carregarConfronto();
    } catch (err) {
      console.error('[Conciliação] Erro ao importar:', err);
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setImportando(false);
    }
  };

  const carregarConfronto = useCallback(async () => {
    if (!contaId) {
      setConfronto(null);
      return;
    }
    const { data } = await supabase.rpc('financeiro_extrato_confronto', { p_conta_id: contaId });
    setConfronto((data as any) || null);
  }, [contaId]);

  useEffect(() => {
    carregarConfronto();
  }, [carregarConfronto, linhas]);

  // ------------------------------------------------------------ sugestões (um título só é sugerido a uma linha)
  const sugestoes = useMemo(() => {
    const pares: { linha: Linha; titulo: TituloAberto; score: number }[] = [];
    for (const l of linhas.filter((x) => x.status === 'PENDENTE')) {
      for (const t of titulos) {
        const score = pontuar(l, t);
        if (score >= SUGESTAO_MINIMA) {
          pares.push({ linha: l, titulo: t, score });
        }
      }
    }
    pares.sort((a, b) => b.score - a.score);
    const usadasL = new Set<string>();
    const usadosT = new Set<string>();
    const out = new Map<string, { titulo: TituloAberto; score: number }>();
    for (const p of pares) {
      if (usadasL.has(p.linha.id) || usadosT.has(p.titulo.id)) {
        continue;
      }
      usadasL.add(p.linha.id);
      usadosT.add(p.titulo.id);
      out.set(p.linha.id, { titulo: p.titulo, score: p.score });
    }
    return out;
  }, [linhas, titulos]);

  // Primeiro o que já está lançado no sistema (não mexe em saldo); depois o título em aberto.
  const sugestoesMov = useMemo(
    () =>
      casarComMovimentos(
        linhas.filter((x) => x.status === 'PENDENTE'),
        movimentos
      ),
    [linhas, movimentos]
  );
  const movimentosSemLinha = useMemo(() => {
    const usados = new Set([...sugestoesMov.values()].map((m) => m.id));
    return movimentos.filter((m) => !usados.has(m.id));
  }, [movimentos, sugestoesMov]);

  const confirmarMovimento = async (l: Linha) => {
    const m = sugestoesMov.get(l.id);
    if (!m) {
      return;
    }
    const { error } = await supabase.rpc('financeiro_conciliar_linha_movimento', {
      p_linha_id: l.id,
      p_movimento_id: m.id,
    });
    if (error) {
      toast.error(traduzirErroFinanceiro(error));
      return;
    }
    toast.success('Conciliado com o lançamento que já estava no sistema; o saldo não mudou.');
    aposMudanca();
  };

  const confirmarSugestao = async (l: Linha) => {
    const s = sugestoes.get(l.id);
    if (!s) {
      return;
    }
    const { error } = await supabase.rpc('financeiro_conciliar_linha', {
      p_linha_id: l.id,
      p_titulo_id: s.titulo.id,
      p_aceitar_diferenca: false,
    });
    if (error) {
      // diferença de valor: abre a janela para o usuário decidir
      if (String(error.message).includes('DIFERENCA')) {
        setConciliar(l);
      } else {
        toast.error(traduzirErroFinanceiro(error));
      }
      return;
    }
    toast.success('Conciliado: o título foi baixado na conta.');
    aposMudanca();
  };

  const desfazer = async (l: Linha) => {
    const { error } = await supabase.rpc('financeiro_desfazer_linha', { p_linha_id: l.id });
    if (error) {
      toast.error(traduzirErroFinanceiro(error));
      return;
    }
    toast.success('Conciliação desfeita.');
    aposMudanca();
  };

  // ------------------------------------------------------------ indicadores e lista
  const conta = contas.find((c) => c.id === contaId);
  const pendentes = linhas.filter((l) => l.status === 'PENDENTE');
  const conciliadas = linhas.filter((l) => l.status === 'CONCILIADA');
  const liquidoPendente = pendentes.reduce((s, l) => s + l.valor, 0);

  const lista = useMemo(() => {
    const termo = busca.trim().toLowerCase();
    return linhas.filter(
      (l) => l.status === aba && (!termo || l.descricao.toLowerCase().includes(termo))
    );
  }, [linhas, aba, busca]);

  const colunas = [
    {
      header: 'Data',
      accessor: (l: Linha) => (
        <span style={{ fontWeight: 700, fontSize: 12 }}>{formatDateBR(l.data)}</span>
      ),
      align: 'left' as const,
    },
    {
      header: 'Descrição no extrato',
      accessor: (l: Linha) => (
        <div style={{ textAlign: 'left' }}>
          <div style={{ fontWeight: 700, fontSize: 12, color: 'hsl(var(--text-main))' }}>
            {l.descricao}
          </div>
          {l.observacao && <div style={{ fontSize: 10, color: '#94a3b8' }}>{l.observacao}</div>}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Valor',
      accessor: (l: Linha) => (
        <span style={{ fontWeight: 900, fontSize: 13, color: l.valor < 0 ? '#e11d48' : '#059669' }}>
          {brl(l.valor)}
        </span>
      ),
      align: 'center' as const,
    },
    {
      header: aba === 'PENDENTE' ? 'Sugestão' : 'Situação',
      accessor: (l: Linha) => {
        if (l.status === 'CONCILIADA') {
          return <span className="status-pill active">Conciliada</span>;
        }
        if (l.status === 'IGNORADA') {
          return <span className="status-pill pending">Ignorada</span>;
        }
        const mv = sugestoesMov.get(l.id);
        if (mv) {
          return (
            <div style={{ textAlign: 'left', fontSize: 11 }}>
              <span className="status-pill active" style={{ marginBottom: 2 }}>
                Já lançado no sistema
              </span>
              <div style={{ color: 'hsl(var(--text-muted))', fontWeight: 600 }}>
                {mv.descricao || 'Movimento da conta'}
              </div>
              <div style={{ color: '#94a3b8' }}>em {formatDateBR(mv.data)}</div>
            </div>
          );
        }
        const s = sugestoes.get(l.id);
        return s ? (
          <div style={{ textAlign: 'left', fontSize: 11 }}>
            <span className="status-pill active" style={{ marginBottom: 2 }}>
              {s.score}% PARECIDO
            </span>
            <div style={{ color: 'hsl(var(--text-muted))', fontWeight: 600 }}>
              {s.titulo.descricao || 'Sem descrição'}
            </div>
            <div style={{ color: '#94a3b8' }}>vence {formatDateBR(s.titulo.data_vencimento)}</div>
          </div>
        ) : (
          <span className="status-pill warning">
            <AlertCircle size={12} /> Sem par
          </span>
        );
      },
      align: 'left' as const,
    },
  ];

  const acoes = (l: Linha) =>
    !canWrite ? null : (
      <div className="modern-actions">
        {l.status === 'PENDENTE' && (sugestoesMov.has(l.id) || sugestoes.has(l.id)) && (
          <button
            className="action-dot success"
            title={
              sugestoesMov.has(l.id)
                ? 'Confirmar: já está lançado no sistema (o saldo não muda)'
                : 'Confirmar a sugestão'
            }
            onClick={() => (sugestoesMov.has(l.id) ? confirmarMovimento(l) : confirmarSugestao(l))}
          >
            <CheckCircle2 size={18} />
          </button>
        )}
        {l.status === 'PENDENTE' && (
          <>
            <button
              className="action-dot info"
              title="Escolher o título"
              onClick={() => setConciliar(l)}
            >
              <Link2 size={18} />
            </button>
            <button
              className="action-dot edit"
              title="Lançar direto (tarifa, rendimento...)"
              onClick={() => setLancar(l)}
            >
              <Zap size={18} />
            </button>
            <button className="action-dot delete" title="Ignorar" onClick={() => setIgnorar(l)}>
              <Ban size={18} />
            </button>
          </>
        )}
        {l.status !== 'PENDENTE' && (
          <button className="action-dot edit" title="Desfazer" onClick={() => desfazer(l)}>
            <Undo2 size={18} />
          </button>
        )}
      </div>
    );

  const abas: { id: Aba; rotulo: string; qtd: number }[] = [
    { id: 'PENDENTE', rotulo: 'Pendentes', qtd: pendentes.length },
    { id: 'CONCILIADA', rotulo: 'Conciliadas', qtd: conciliadas.length },
    {
      id: 'IGNORADA',
      rotulo: 'Ignoradas',
      qtd: linhas.filter((l) => l.status === 'IGNORADA').length,
    },
  ];

  return (
    <div className="recon-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro', href: '/financeiro/intelligence' },
              { label: 'Conciliação Bancária' },
            ]}
          />
          <h1 className="page-title">Conciliação Bancária</h1>
          <p className="page-subtitle">
            Importe o extrato do banco e confira, lançamento a lançamento, o que já está no sistema.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={aposMudanca}>
            <RefreshCw size={18} />
            Atualizar
          </button>
          {canWrite && (
            <label
              className={`primary-btn ${importando || !contaId ? 'disabled' : ''}`}
              style={{ cursor: 'pointer' }}
            >
              <Upload size={18} />
              {importando ? 'Importando...' : 'Importar extrato (OFX/CSV)'}
              <input
                type="file"
                style={{ display: 'none' }}
                accept=".ofx,.csv,.txt"
                onChange={importar}
                disabled={importando}
              />
            </label>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        <TauzeStatCard
          label="Saldo no sistema"
          value={conta ? brl(Number(conta.saldo_atual || 0)) : '---'}
          icon={Wallet}
          color="#3b82f6"
          progress={conta ? 100 : 0}
          change={conta ? conta.descricao || conta.banco : 'Selecione uma conta'}
          periodLabel="Conta selecionada"
        />
        <TauzeStatCard
          label="Pendentes de conciliar"
          value={String(pendentes.length)}
          icon={AlertCircle}
          color="#f59e0b"
          progress={linhas.length ? (pendentes.length / linhas.length) * 100 : 0}
          change={pendentes.length ? `Resultado líquido ${brl(liquidoPendente)}` : 'Nada pendente'}
          periodLabel="Extrato importado"
        />
        <TauzeStatCard
          label="Conciliadas"
          value={String(conciliadas.length)}
          icon={CheckCircle2}
          color="#10b981"
          progress={linhas.length ? (conciliadas.length / linhas.length) * 100 : 0}
          change={
            linhas.length
              ? `${Math.round((conciliadas.length / linhas.length) * 100)}% do extrato`
              : 'Sem extrato'
          }
          periodLabel="Extrato importado"
        />
        <TauzeStatCard
          label="Com sugestão automática"
          value={String(new Set([...sugestoes.keys(), ...sugestoesMov.keys()]).size)}
          icon={Zap}
          color="#8b5cf6"
          progress={
            pendentes.length
              ? (new Set([...sugestoes.keys(), ...sugestoesMov.keys()]).size / pendentes.length) *
                100
              : 0
          }
          change="Valor, data e nome parecidos"
          periodLabel="Pendentes"
        />
      </div>

      {confronto && (
        <div
          className={`status-pill ${Math.abs(confronto.diferenca) < 0.005 ? 'active' : 'warning'}`}
          style={{ margin: '0 0 12px', display: 'inline-flex', gap: 6 }}
        >
          Saldo do extrato em {new Date(`${confronto.data}T12:00:00`).toLocaleDateString('pt-BR')}:{' '}
          {brl(confronto.saldo_extrato)} · no sistema: {brl(confronto.saldo_sistema)} ·{' '}
          {Math.abs(confronto.diferenca) < 0.005
            ? 'conferem'
            : `diferença de ${brl(Math.abs(confronto.diferenca))}`}
        </div>
      )}

      <div className="tauze-controls-row">
        <div style={{ minWidth: 280 }}>
          <SearchableSelect
            value={contaId}
            onChange={(v: string) => setContaId(v)}
            options={
              contas.length
                ? contas.map((c) => ({
                    value: c.id,
                    label: `${c.descricao || c.banco} (${c.banco})`,
                  }))
                : [{ value: '', label: 'Nenhuma conta cadastrada' }]
            }
          />
        </div>
        <div className="tauze-tab-group">
          {abas.map((a) => (
            <button
              key={a.id}
              className={`tauze-tab-item ${aba === a.id ? 'active' : ''}`}
              onClick={() => setAba(a.id)}
            >
              {a.rotulo} ({a.qtd})
            </button>
          ))}
        </div>
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar na descrição do extrato..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
      </div>

      <div className="management-content">
        <ModernTable
          emptyState={
            <EmptyState
              title={
                !contas.length
                  ? 'Cadastre uma conta bancária'
                  : linhas.length
                    ? 'Nenhum lançamento nesta aba'
                    : 'Nenhum extrato importado'
              }
              description={
                !contas.length
                  ? 'A conciliação compara o extrato do banco com o que está no Financeiro. Comece cadastrando a conta em Contas Bancárias.'
                  : linhas.length
                    ? 'Mude a aba ou limpe a busca.'
                    : 'Baixe o extrato no internet banking (OFX ou CSV) e use “Importar extrato”.'
              }
              icon={FileText}
            />
          }
          data={lista}
          columns={colunas}
          loading={loading}
          hideHeader={true}
          actions={acoes}
        />
      </div>

      {movimentosSemLinha.length > 0 && (
        <section
          className="management-content"
          style={{ marginTop: 16, fontSize: 12, color: 'hsl(var(--text-muted))' }}
        >
          <strong>No sistema e não no banco ({movimentosSemLinha.length})</strong>
          <div style={{ color: '#94a3b8', marginBottom: 6 }}>
            Lançamentos desta conta que não apareceram no extrato importado (cheque a compensar,
            pagamento de outra data ou extrato incompleto).
          </div>
          {movimentosSemLinha.slice(0, 12).map((m) => (
            <div key={m.id} style={{ display: 'flex', gap: 12 }}>
              <span>{formatDateBR(m.data)}</span>
              <span style={{ flex: 1 }}>{m.descricao || 'Movimento'}</span>
              <strong style={{ color: m.tipo === 'DEBITO' ? '#e11d48' : '#059669' }}>
                {brl(m.tipo === 'DEBITO' ? -m.valor : m.valor)}
              </strong>
            </div>
          ))}
        </section>
      )}

      <ConciliarLinhaPanel
        linha={conciliar}
        titulos={titulos}
        onClose={() => setConciliar(null)}
        onDone={aposMudanca}
      />
      <LancarDiretoPanel
        linha={lancar}
        categorias={categorias}
        fazendas={fazendas}
        fazendaPadrao={activeFarmId || ''}
        onClose={() => setLancar(null)}
        onDone={aposMudanca}
      />
      <IgnorarLinhaPanel linha={ignorar} onClose={() => setIgnorar(null)} onDone={aposMudanca} />

      <style>{`
        .next-gen-kpi-grid { display: grid !important; grid-template-columns: repeat(4, 1fr) !important; gap: 20px !important; margin-bottom: 32px !important; }
        @media (max-width: 1400px) { .next-gen-kpi-grid { grid-template-columns: repeat(2, 1fr) !important; } }
        @media (max-width: 768px) { .next-gen-kpi-grid { grid-template-columns: 1fr !important; } }
        .primary-btn.disabled { opacity: 0.6; pointer-events: none; }
      `}</style>
    </div>
  );
};
