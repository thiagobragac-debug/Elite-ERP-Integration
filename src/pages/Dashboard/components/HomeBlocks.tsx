import React from 'react';
import { useNavigate } from 'react-router-dom';
import {
  AlertCircle,
  Beef,
  Boxes,
  CalendarClock,
  CheckCircle2,
  Circle,
  Clock,
  Fuel,
  HeartPulse,
  Pill,
  Scale,
  Syringe,
  TrendingUp,
  Wallet,
  Receipt,
  ShieldAlert,
  Plus,
  ArrowRight,
} from 'lucide-react';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { fmtMoeda, fmtNum, diaNum, isoDeDiaNum } from '../homeCalc';
import { getTodayStr } from '../../../utils/date';
import type { HomeData, Atividade } from '../hooks/useExecutiveData';

// ── Hoje na fazenda ──────────────────────────────────────────────────────────

interface Linha {
  chave: string;
  icone: React.ReactNode;
  rotulo: string;
  qtd: number;
  extra?: string;
  tom: 'alerta' | 'info';
  href: string;
}

export const TodayPanel: React.FC<{
  d: HomeData;
  podeFinanceiro: boolean;
  podeEstoque: boolean;
}> = ({ d, podeFinanceiro, podeEstoque }) => {
  const navigate = useNavigate();
  const linhas: Linha[] = [];

  if (d.sanidade) {
    linhas.push({
      chave: 'san-atr',
      icone: <Syringe size={16} />,
      rotulo: 'Manejos sanitários atrasados',
      qtd: d.sanidade.atrasados,
      tom: 'alerta',
      href: '/bovinocultura/sanidade',
    });
    linhas.push({
      chave: 'san-hoje',
      icone: <CalendarClock size={16} />,
      rotulo: 'Manejos sanitários para hoje',
      qtd: d.sanidade.hoje,
      tom: 'info',
      href: '/bovinocultura/sanidade',
    });
    linhas.push({
      chave: 'san-7',
      icone: <Pill size={16} />,
      rotulo: 'Manejos nos próximos 7 dias',
      qtd: d.sanidade.proximos7,
      tom: 'info',
      href: '/bovinocultura/sanidade',
    });
  }
  if (d.resumo && Number.isFinite(Number(d.resumo.carencia_animais))) {
    linhas.push({
      chave: 'carencia',
      icone: <ShieldAlert size={16} />,
      rotulo: 'Animais em carência (abate bloqueado)',
      qtd: Number(d.resumo.carencia_animais),
      tom: 'alerta',
      href: '/bovinocultura/animal',
    });
  }
  if (podeEstoque && d.estoque) {
    linhas.push({
      chave: 'est-min',
      icone: <Boxes size={16} />,
      rotulo: 'Itens abaixo do estoque mínimo',
      qtd: d.estoque.abaixoMinimo,
      tom: 'alerta',
      href: '/estoque/insumo',
    });
  }
  if (podeFinanceiro && d.titulos) {
    linhas.push({
      chave: 'pagar-venc',
      icone: <Wallet size={16} />,
      rotulo: 'Contas a pagar vencidas',
      qtd: d.titulos.pagarVencidas.qtd,
      extra: d.titulos.pagarVencidas.qtd > 0 ? fmtMoeda(d.titulos.pagarVencidas.valor) : undefined,
      tom: 'alerta',
      href: '/financeiro/pagar',
    });
    linhas.push({
      chave: 'pagar-7',
      icone: <Wallet size={16} />,
      rotulo: 'Contas a pagar nos próximos 7 dias',
      qtd: d.titulos.pagarSemana.qtd,
      extra: d.titulos.pagarSemana.qtd > 0 ? fmtMoeda(d.titulos.pagarSemana.valor) : undefined,
      tom: 'info',
      href: '/financeiro/pagar',
    });
    linhas.push({
      chave: 'receber-venc',
      icone: <Receipt size={16} />,
      rotulo: 'Contas a receber vencidas',
      qtd: d.titulos.receberVencidas.qtd,
      extra:
        d.titulos.receberVencidas.qtd > 0 ? fmtMoeda(d.titulos.receberVencidas.valor) : undefined,
      tom: 'alerta',
      href: '/financeiro/receber',
    });
  }

  const pendentes = linhas.filter((l) => l.qtd > 0);
  return (
    <section className="today-panel" aria-label="Hoje na fazenda">
      <div className="panel-header">
        <h3>Hoje na fazenda</h3>
        <span className="today-badge">
          {pendentes.length === 0
            ? 'Tudo em dia'
            : `${pendentes.length} ${pendentes.length === 1 ? 'ponto' : 'pontos'} de atenção`}
        </span>
      </div>
      {linhas.length === 0 ? (
        <p className="today-empty">Sem pendências para mostrar.</p>
      ) : (
        <ul className="today-list">
          {linhas.map((l) => (
            <li key={l.chave}>
              <button
                type="button"
                className={`today-row ${l.qtd > 0 ? l.tom : 'zero'}`}
                onClick={() => navigate(l.href)}
              >
                <span className="today-ico">{l.icone}</span>
                <span className="today-label">{l.rotulo}</span>
                {l.extra && <span className="today-extra">{l.extra}</span>}
                <span className="today-qtd">{fmtNum(l.qtd)}</span>
                <ArrowRight size={14} className="today-go" />
              </button>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
};

// ── Ações rápidas ────────────────────────────────────────────────────────────

export const QuickActions: React.FC<{
  canCreate: boolean;
  can: (modulo: string, acao?: 'read' | 'write' | 'approve' | 'delete') => boolean;
}> = ({ canCreate, can }) => {
  const navigate = useNavigate();
  const acoes = [
    {
      id: 'pes',
      rotulo: 'Pesagem',
      icone: <Scale size={16} />,
      href: '/bovinocultura/pesagem',
      ok: can('bovinocultura_pesagem', 'write'),
    },
    {
      id: 'man',
      rotulo: 'Manejo sanitário',
      icone: <HeartPulse size={16} />,
      href: '/bovinocultura/sanidade',
      ok: can('bovinocultura_sanidade', 'write'),
    },
    {
      id: 'lote',
      rotulo: 'Movimentar lote',
      icone: <Beef size={16} />,
      href: '/bovinocultura/lote',
      ok: can('bovinocultura_lotes', 'write'),
    },
    {
      id: 'ani',
      rotulo: 'Novo animal',
      icone: <Plus size={16} />,
      href: '/bovinocultura/animal',
      ok: can('bovinocultura_animais', 'write'),
    },
    {
      id: 'abast',
      rotulo: 'Abastecimento',
      icone: <Fuel size={16} />,
      href: '/frota/abastecimento',
      ok: can('frota', 'write'),
    },
    {
      id: 'pagar',
      rotulo: 'Conta a pagar',
      icone: <Wallet size={16} />,
      href: '/financeiro/pagar',
      ok: can('financeiro', 'write'),
    },
  ].filter((a) => a.ok);

  return (
    <div className="quick-actions" role="group" aria-label="Ações rápidas">
      {acoes.map((a) => (
        <button
          key={a.id}
          type="button"
          className="quick-btn"
          disabled={!canCreate}
          title={canCreate ? undefined : 'Selecione uma fazenda para lançar'}
          onClick={() => navigate(a.href)}
        >
          {a.icone}
          <span>{a.rotulo}</span>
        </button>
      ))}
      {!canCreate && <span className="quick-hint">Selecione uma fazenda para lançar.</span>}
    </div>
  );
};

// ── Análise estratégica (projeção por lote, desvio de meta, carência) ───────

export const StrategicInsights: React.FC<{ d: HomeData; gmdMeta: number }> = ({ d, gmdMeta }) => {
  const navigate = useNavigate();
  const hoje = getTodayStr();

  const proximo = d.projecao.find((p) => p.dias !== null);
  let projTxt = '---';
  let projRodape = 'Sem lote com 2 pesagens válidas';
  if (proximo) {
    if (proximo.dias === 0) {
      projTxt = 'Pronto';
      projRodape = `${proximo.nome} · ${fmtNum(proximo.pesoMedio, 0)} kg (alvo ${fmtNum(d.pesoAlvo)} kg)`;
    } else {
      const data = isoDeDiaNum(diaNum(hoje) + (proximo.dias as number));
      projTxt = new Date(`${data}T12:00:00`)
        .toLocaleDateString('pt-BR', { month: 'short', year: 'numeric' })
        .toUpperCase();
      projRodape = `${proximo.nome} · ${fmtNum(proximo.pesoMedio, 0)} kg, GMD ${fmtNum(proximo.gmd ?? 0, 2)}`;
    }
  }

  const g = d.gmd?.gmd;
  const desvio = g === null || g === undefined ? null : ((g - gmdMeta) / gmdMeta) * 100;
  const carencia = d.resumo ? Number(d.resumo.carencia_animais) : NaN;

  return (
    <div className="insight-cards-stack">
      <div
        className="insight-card-mini clickable"
        role="button"
        tabIndex={0}
        onClick={() => navigate('/bovinocultura/lote')}
        onKeyDown={(e) => e.key === 'Enter' && navigate('/bovinocultura/lote')}
      >
        <div className="i-header">
          <div className="h-left">
            <TrendingUp size={12} className="text-success" />
            <span>Próximo lote a fechar</span>
          </div>
        </div>
        <div className="i-value">{projTxt}</div>
        <div className="i-footer">{projRodape}</div>
      </div>

      <div
        className={`insight-card-mini clickable ${desvio !== null && desvio < 0 ? 'warning' : ''}`}
        role="button"
        tabIndex={0}
        onClick={() => navigate('/bovinocultura/pesagem')}
        onKeyDown={(e) => e.key === 'Enter' && navigate('/bovinocultura/pesagem')}
      >
        <div className="i-header">
          <div className="h-left">
            <AlertCircle size={12} className="text-warning" />
            <span>Desvio da meta de GMD</span>
          </div>
        </div>
        <div className="i-value">
          {desvio === null ? '---' : `${desvio > 0 ? '+' : ''}${fmtNum(desvio, 1)}%`}
        </div>
        <div className="i-footer">Meta {fmtNum(gmdMeta, 2)} kg/dia (ajuste no Studio)</div>
      </div>

      <div
        className={`insight-card-mini clickable ${carencia > 0 ? 'warning' : 'success'}`}
        role="button"
        tabIndex={0}
        onClick={() => navigate('/bovinocultura/dashboard')}
        onKeyDown={(e) => e.key === 'Enter' && navigate('/bovinocultura/dashboard')}
      >
        <div className="i-header">
          <div className="h-left">
            <ShieldAlert size={12} className="text-brand" />
            <span>Carência de abate</span>
          </div>
        </div>
        <div className="i-value">{Number.isFinite(carencia) ? fmtNum(carencia) : '---'}</div>
        <div className="i-footer">
          {!Number.isFinite(carencia)
            ? 'Indisponível agora'
            : carencia > 0
              ? 'animais com abate bloqueado'
              : 'Todos liberados para abate'}
        </div>
      </div>
    </div>
  );
};

// ── Atividades recentes (eventos reais) ──────────────────────────────────────

const iconeAtividade = (t: Atividade['tipo']) =>
  t === 'pesagem' ? (
    <Scale size={18} />
  ) : t === 'sanidade' ? (
    <Syringe size={18} />
  ) : (
    <HeartPulse size={18} />
  );

export const ActivityFeed: React.FC<{ itens: Atividade[]; erro: boolean }> = ({ itens, erro }) => {
  const navigate = useNavigate();
  if (erro) {
    return (
      <EmptyState
        title="Não foi possível carregar"
        description="Tente sincronizar novamente."
        icon={AlertCircle}
      />
    );
  }
  if (itens.length === 0) {
    return (
      <EmptyState
        title="Sem atividades recentes"
        description="Pesagens, manejos e eventos reprodutivos lançados aparecem aqui."
        icon={Clock}
      />
    );
  }
  return (
    <>
      {itens.map((a) => (
        <div
          key={a.id}
          className="activity-item clickable"
          role="button"
          tabIndex={0}
          onClick={() => navigate(a.href)}
          onKeyDown={(e) => e.key === 'Enter' && navigate(a.href)}
        >
          <div className={`activity-icon tipo-${a.tipo}`}>{iconeAtividade(a.tipo)}</div>
          <div className="activity-info">
            <h4>{a.titulo}</h4>
            <p>{a.detalhe}</p>
            <span className="activity-time">
              {new Date(a.quando).toLocaleString('pt-BR', {
                day: '2-digit',
                month: '2-digit',
                hour: '2-digit',
                minute: '2-digit',
              })}
            </span>
          </div>
        </div>
      ))}
    </>
  );
};

// ── Checklist de implantação (conta sem dados) ───────────────────────────────

export const OnboardingChecklist: React.FC<{
  animais: number;
  pastos: number;
  temPesagem: boolean;
}> = ({ animais, pastos, temPesagem }) => {
  const navigate = useNavigate();
  const passos = [
    {
      ok: pastos > 0,
      rotulo: 'Cadastrar os pastos (área e capacidade)',
      href: '/bovinocultura/pasto',
    },
    { ok: animais > 0, rotulo: 'Cadastrar ou importar o rebanho', href: '/bovinocultura/animal' },
    { ok: temPesagem, rotulo: 'Lançar a primeira pesagem', href: '/bovinocultura/pesagem' },
    { ok: false, rotulo: 'Cadastrar uma conta bancária', href: '/financeiro/contas' },
  ];
  return (
    <section className="onboarding-card" aria-label="Primeiros passos">
      <h3>Comece por aqui</h3>
      <p>Os indicadores aparecem conforme você lança os dados. Quatro passos para começar:</p>
      <ul>
        {passos.map((p) => (
          <li key={p.rotulo}>
            <button type="button" onClick={() => navigate(p.href)}>
              {p.ok ? <CheckCircle2 size={18} color="#10b981" /> : <Circle size={18} />}
              <span className={p.ok ? 'feito' : ''}>{p.rotulo}</span>
            </button>
          </li>
        ))}
      </ul>
    </section>
  );
};
