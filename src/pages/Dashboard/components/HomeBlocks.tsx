import { quantos } from '../../../lib/concordar';
import React from 'react';
import { useNavigate } from 'react-router-dom';
import {
  AlertCircle,
  Beef,
  Boxes,
  CalendarClock,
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
import { DEFINA_A_META } from '../kpiCatalog';
import type { HomeData, Atividade, FonteHome } from '../hooks/useExecutiveData';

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

/** Fontes do painel do dia e como chamar cada uma quando não carrega. */
const FONTES_DO_DIA: [FonteHome, string][] = [
  ['financeiro', 'Contas a pagar e a receber'],
  ['sanidade', 'Manejos sanitários'],
  ['resumo', 'Animais em carência'],
  ['estoque', 'Estoque'],
];

export const TodayPanel: React.FC<{
  d: HomeData;
  podeFinanceiro: boolean;
  podeEstoque: boolean;
  falhou: ReadonlySet<FonteHome>;
  carregandoFonte: ReadonlySet<FonteHome>;
  recarregar: () => void;
}> = ({ d, podeFinanceiro, podeEstoque, falhou, carregandoFonte, recarregar }) => {
  const navigate = useNavigate();
  const naoCarregou = FONTES_DO_DIA.filter(([f]) => falhou.has(f));
  const carregando = FONTES_DO_DIA.some(([f]) => carregandoFonte.has(f));
  const linhas: Linha[] = [];
  if (podeFinanceiro && d.titulos) {
    const { pagarVencidas, pagarSemana, receberVencidas, receberSemana } = d.titulos;
    const conta = (
      chave: string,
      rotulo: string,
      t: { qtd: number; valor: number },
      tom: Linha['tom'],
      href: string
    ) =>
      linhas.push({
        chave,
        icone: href.endsWith('pagar') ? <Wallet size={16} /> : <Receipt size={16} />,
        rotulo,
        qtd: t.qtd,
        extra: t.qtd > 0 ? fmtMoeda(t.valor) : undefined,
        tom,
        href,
      });
    conta('pagar-venc', 'Contas a pagar vencidas', pagarVencidas, 'alerta', '/financeiro/pagar');
    conta('pagar-7', 'Contas a pagar em 7 dias', pagarSemana, 'info', '/financeiro/pagar');
    conta(
      'receber-venc',
      'Contas a receber vencidas',
      receberVencidas,
      'alerta',
      '/financeiro/receber'
    );
    conta('receber-7', 'Contas a receber em 7 dias', receberSemana, 'info', '/financeiro/receber');
  }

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
    linhas.push({
      chave: 'est-venc',
      icone: <CalendarClock size={16} />,
      rotulo: 'Insumos vencidos ou perto de vencer',
      qtd: d.estoque.vencendo,
      tom: 'alerta',
      href: '/estoque/dashboard',
    });
  }
  const pendentes = linhas.filter((l) => l.qtd > 0);
  return (
    <section className="today-panel" aria-label="Hoje na fazenda">
      <div className="panel-header">
        <h3>Hoje na fazenda</h3>
        <span className="today-badge">
          {pendentes.length > 0
            ? `${pendentes.length} ${pendentes.length === 1 ? 'ponto' : 'pontos'} de atenção`
            : naoCarregou.length > 0
              ? 'Não foi possível carregar tudo'
              : carregando
                ? 'Carregando…'
                : linhas.length > 0
                  ? 'Tudo em dia'
                  : ''}
        </span>
      </div>
      {linhas.length === 0 && naoCarregou.length === 0 ? (
        <p className="today-empty">
          {carregando ? 'Carregando as pendências…' : 'Sem pendências para mostrar.'}
        </p>
      ) : (
        <ul className="today-list">
          {naoCarregou.map(([f, nome]) => (
            <li key={f}>
              <button type="button" className="today-row falha" onClick={recarregar}>
                <span className="today-ico">
                  <AlertCircle size={16} />
                </span>
                <span className="today-label">{nome}: não foi possível carregar</span>
                <span className="today-extra">Tentar de novo</span>
              </button>
            </li>
          ))}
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

// ── Rebanho por categoria (PNL-04) ───────────────────────────────────────────

export const RebanhoPorCategoria: React.FC<{
  d: HomeData;
  falhou: boolean;
  carregando: boolean;
}> = ({ d, falhou, carregando }) => {
  const total = d.categorias.reduce(
    (t, l) => ({
      cabecas: t.cabecas + l.cabecas,
      comPeso: t.comPeso + l.comPeso,
      kg: t.kg + (l.pesoMedio ?? 0) * l.comPeso,
      arrobas: t.arrobas + l.arrobas,
    }),
    { cabecas: 0, comPeso: 0, kg: 0, arrobas: 0 }
  );
  const semPeso = total.cabecas - total.comPeso;
  return (
    <section className="today-panel" aria-label="Rebanho por categoria">
      <div className="panel-header">
        <h3>Rebanho por categoria</h3>
        {total.cabecas > 0 && (
          <span className="today-badge">@ em pé, com rendimento de {fmtNum(d.rendimentoPct)}%</span>
        )}
      </div>
      {falhou || total.cabecas === 0 ? (
        <p className="today-empty">
          {falhou
            ? 'Não foi possível carregar. Use “Atualizar” para tentar de novo.'
            : carregando
              ? 'Carregando o rebanho…'
              : 'Sem animais ativos.'}
        </p>
      ) : (
        <div className="categorias-rolagem">
          <table className="categorias-tabela">
            <thead>
              <tr>
                <th scope="col">Categoria</th>
                <th scope="col">Cabeças</th>
                <th scope="col">Peso médio</th>
                <th scope="col">@ em pé</th>
              </tr>
            </thead>
            <tbody>
              {d.categorias.map((l) => (
                <tr key={l.categoria}>
                  <th scope="row">{l.categoria}</th>
                  <td>{fmtNum(l.cabecas)}</td>
                  <td>{l.pesoMedio === null ? 'sem peso' : `${fmtNum(l.pesoMedio)} kg`}</td>
                  <td>{l.comPeso > 0 ? fmtNum(l.arrobas) : '---'}</td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr>
                <th scope="row">Total</th>
                <td>{fmtNum(total.cabecas)}</td>
                <td>{total.comPeso > 0 ? `${fmtNum(total.kg / total.comPeso)} kg` : 'sem peso'}</td>
                <td>{total.comPeso > 0 ? fmtNum(total.arrobas) : '---'}</td>
              </tr>
            </tfoot>
          </table>
          {semPeso > 0 && (
            <p className="today-empty">
              {semPeso === 1
                ? '1 animal sem peso ficou fora das @ e do peso médio.'
                : `${quantos(fmtNum(semPeso), 'animal', 'animais')} sem peso ficaram fora das @ e do peso médio.`}
            </p>
          )}
        </div>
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

export const StrategicInsights: React.FC<{
  d: HomeData;
  gmdMeta: number | null;
  falhou: ReadonlySet<FonteHome>;
  carregandoFonte: ReadonlySet<FonteHome>;
}> = ({ d, gmdMeta, falhou, carregandoFonte }) => {
  const navigate = useNavigate();
  const hoje = getTodayStr();

  const proximo = d.projecao.find((p) => p.dias !== null);
  /** "não foi possível carregar" / "carregando" da fonte; null = o número pode ser mostrado */
  const situacao = (f: FonteHome) =>
    falhou.has(f) ? 'Não foi possível carregar' : carregandoFonte.has(f) ? 'Carregando…' : null;
  let projTxt = '---';
  let projRodape =
    situacao('pesagens') ??
    (d.semLoteDeEngorda
      ? 'Sem lote em recria ou engorda'
      : d.projecao.length > 0
        ? 'Nenhum lote com ganho nas pesagens de 30 dias'
        : 'Sem lote pesado nos últimos 90 dias');
  if (proximo) {
    if (proximo.dias === 0) {
      projTxt = 'Pronto';
      projRodape = `${proximo.nome} · ${fmtNum(proximo.pesoMedio, 0)} kg (alvo ${fmtNum(proximo.pesoAlvo)} kg)`;
    } else {
      const data = isoDeDiaNum(diaNum(hoje) + (proximo.dias as number));
      projTxt = new Date(`${data}T12:00:00`).toLocaleDateString('pt-BR', {
        month: 'short',
        year: 'numeric',
      });
      projRodape = `${proximo.nome} · ${fmtNum(proximo.pesoMedio, 0)} kg, faltam ${fmtNum(
        proximo.pesoAlvo - proximo.pesoMedio,
        0
      )} kg a ${fmtNum(proximo.gmd ?? 0, 2)} kg/dia`;
    }
  }

  const g = d.gmd?.gmd;
  const desvio =
    g === null || g === undefined || gmdMeta === null ? null : ((g - gmdMeta) / gmdMeta) * 100;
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
        <div className="i-footer">
          {desvio === null && situacao('gmd')
            ? situacao('gmd')
            : gmdMeta === null
              ? (situacao('metaGmd') ?? DEFINA_A_META)
              : `Meta ${fmtNum(gmdMeta, 2)} kg/dia`}
        </div>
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
            ? (situacao('resumo') ?? 'Indisponível agora')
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
        description="Use “Atualizar” para tentar de novo."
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
