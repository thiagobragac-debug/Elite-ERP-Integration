import { concordar } from '../../lib/concordar';
import { DreConciliacaoLotes } from './components/DreConciliacaoLotes';
import React, { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { AlertTriangle, FileText, Percent, Receipt, TrendingUp, Wallet } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { avisoSemCustoOrigem } from '../../utils/valorImplantacao';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CartoesSemDados } from '../../components/Cards/CartoesSemDados';
import { SearchableSelect } from '../../components/Forms/SearchableSelect';
import { emitenteAtual, exportToBrazilianCSV } from '../../utils/export';
import { lerTudo } from '../../utils/supabasePaging';
import { formatDateBR, getTodayStr } from '../../utils/date';
import {
  intervaloDre,
  montarDre,
  type LinhaDre,
  type LinhaServidorDre,
  type PeriodoDre,
  type RegimeDre,
} from '../../utils/dre';
import { traduzirErroFinanceiro } from './titulos';
import { useCentrosCusto } from './centrosCusto';
import { SemCategoriaPanel } from './components/SemCategoriaPanel';
import { ResultadoPorCentro } from './components/ResultadoPorCentro';

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (v: number) =>
  v === 0 ? '—' : v.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const MES = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];
const rotuloMes = (iso: string) => `${MES[Number(iso.slice(5, 7)) - 1]}/${iso.slice(2, 4)}`;

const PERIODOS: { value: PeriodoDre; label: string }[] = [
  { value: 'mes', label: 'Este mês' },
  { value: 'trimestre', label: 'Este trimestre' },
  { value: 'ano', label: 'Este ano' },
  { value: 'safra', label: 'Safra (julho a junho)' },
  { value: 'personalizado', label: 'Escolher datas' },
];

/** DRE gerencial: competência ou caixa, mês a mês, com as somas feitas no servidor (`financeiro_dre`). */
export const Dre: React.FC = () => {
  const { activeFarmId, activeTenantId } = useFarmFilter();
  const [periodo, setPeriodo] = useState<PeriodoDre>('ano');
  const [datas, setDatas] = useState(() => intervaloDre('ano', getTodayStr()));
  const [regime, setRegime] = useState<RegimeDre>('COMPETENCIA');
  const [centro, setCentro] = useState('');
  const { opcoes: opcoesCentro } = useCentrosCusto();
  const [classificar, setClassificar] = useState(false);

  const { inicio, fim } = datas;
  const periodoValido = !!inicio && !!fim && inicio <= fim;

  const { data, isLoading, error } = useQuery({
    queryKey: ['financeiro_dre', activeTenantId, activeFarmId, inicio, fim, regime, centro],
    enabled: !!activeTenantId && periodoValido,
    queryFn: async () => {
      // uma linha por conta e por mês: período de vários anos passa de mil linhas
      const { data: linhas, error: erro } = await lerTudo<LinhaServidorDre>(
        supabase
          .rpc('financeiro_dre', {
            p_inicio: inicio,
            p_fim: fim,
            p_fazenda: activeFarmId || null,
            p_regime: regime,
            p_centro_custo: centro || null,
          })
          .order('mes')
          .order('grupo')
          .order('linha') as any
      );
      if (erro) {
        throw erro;
      }
      return (linhas || []) as LinhaServidorDre[];
    },
  });

  // Segunda fase: depreciação das máquinas e variação do valor do rebanho. Se falhar, o DRE segue sem elas.
  const { data: economico, isError: economicoFalhou } = useQuery({
    queryKey: ['financeiro_dre_economico', activeTenantId, activeFarmId, inicio, fim, centro],
    enabled: !!activeTenantId && periodoValido && regime === 'COMPETENCIA',
    queryFn: async () => {
      const { data: linhas, error: erro } = await supabase.rpc('financeiro_dre_economico', {
        p_inicio: inicio,
        p_fim: fim,
        p_fazenda: activeFarmId || null,
        p_centro_custo: centro || null,
      });
      if (erro) {
        // FIN-12: a falha precisa aparecer na tela (antes o DRE saía sem depreciação nem rebanho, sem aviso).
        throw erro;
      }
      return (linhas || []) as LinhaServidorDre[];
    },
  });

  // V-11: animal vendido sem custo de origem deixa o resultado maior do que é
  const { data: origem } = useQuery({
    queryKey: ['vendas_sem_custo_origem', activeTenantId, activeFarmId, inicio, fim],
    enabled:
      !!activeTenantId &&
      periodoValido &&
      regime === 'COMPETENCIA' &&
      (!centro || centro.toLowerCase() === 'bovinocultura'),
    queryFn: async () => {
      const { data: r, error: erro } = await supabase.rpc(
        'vendas_sem_custo_origem' as never,
        {
          p_inicio: inicio,
          p_fim: fim,
          p_fazenda: activeFarmId || null,
        } as never
      );
      if (erro) {
        throw erro;
      }
      return r as unknown as { vendidos: number; sem_custo: number };
    },
  });
  const avisoOrigem = avisoSemCustoOrigem(origem?.sem_custo, origem?.vendidos);

  const dre = useMemo(
    () => (periodoValido ? montarDre(data || [], inicio, fim, regime, economico || []) : null),
    [data, economico, inicio, fim, regime, periodoValido]
  );
  const caixa = regime === 'CAIXA';
  const vazio = !isLoading && !error && (data || []).length === 0;
  const umMes = (dre?.meses.length || 0) <= 1;

  const mudaPeriodo = (p: PeriodoDre) => {
    setPeriodo(p);
    if (p !== 'personalizado') {
      setDatas(intervaloDre(p, getTodayStr()));
    }
  };

  const exportar = () => {
    if (!dre) {
      return;
    }
    exportToBrazilianCSV(
      dre.linhas,
      [
        {
          header: 'Linha',
          accessor: (l: LinhaDre) =>
            l.nivel === 'item'
              ? `   ${l.linha}`
              : l.nivel === 'info'
                ? `${l.linha} (não entra no resultado)`
                : l.linha,
        },
        ...dre.meses.map((m, i) => ({
          header: rotuloMes(m),
          accessor: (l: LinhaDre) => l.porMes[i].toFixed(2).replace('.', ','),
        })),
        { header: 'Total', accessor: (l: LinhaDre) => l.valor.toFixed(2).replace('.', ',') },
        {
          header: '% da receita líquida',
          accessor: (l: LinhaDre) => (l.pct === null ? '' : String(l.pct).replace('.', ',')),
        },
      ],
      `DRE_${caixa ? 'caixa' : 'competencia'}_${inicio}_a_${fim}`,
      [
        ['Relatório', `DRE por ${caixa ? 'caixa' : 'competência'}`],
        ['Empresa', emitenteAtual()?.nome ?? ''],
        ['Período', `${formatDateBR(inicio)} a ${formatDateBR(fim)}`],
        ['Centro de custo', centro || 'Todos'],
        ...(economicoFalhou && !caixa
          ? [['Atenção', 'Incompleto: sem depreciação das máquinas nem variação do rebanho.']]
          : []),
        ...(avisoOrigem && !caixa ? [['Atenção', avisoOrigem]] : []),
      ]
    );
  };

  const estiloLinha = (l: LinhaDre): React.CSSProperties => ({
    borderTop: '1px solid hsl(var(--border))',
    fontWeight: l.nivel === 'total' ? 800 : l.nivel === 'secao' ? 700 : 400,
    background: l.nivel === 'total' ? 'hsl(var(--bg-main))' : undefined,
    color: l.nivel === 'info' ? 'hsl(var(--text-muted))' : 'hsl(var(--text-main))',
    fontStyle: l.nivel === 'info' ? 'italic' : undefined,
  });

  return (
    <div className="tela-em-coluna animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Financeiro', href: '/financeiro/intelligence' }, { label: 'DRE' }]}
          />
          <h1 className="page-title">Resultado (DRE)</h1>
          <p className="page-subtitle">
            {caixa
              ? 'O que entrou e saiu das contas no período. O total bate com o Livro caixa.'
              : 'Quanto a fazenda ganhou no período. Gado e insumo comprados só viram custo quando são vendidos ou consumidos.'}
          </p>
        </div>
      </header>

      {(!dre || error) && (
        <CartoesSemDados
          rotulos={
            caixa
              ? ['Entradas', 'Saídas', 'Variação do caixa', 'Sobra sobre as entradas']
              : ['Receita líquida', 'Custos e despesas', 'Resultado', 'Margem']
          }
          falhou={!!error}
        />
      )}

      {dre && !error && (
        <>
          <div className="next-gen-kpi-grid">
            <TauzeStatCard
              label={caixa ? 'Entradas' : 'Receita líquida'}
              value={brl(caixa ? dre.receitaBruta : dre.receitaLiquida)}
              icon={TrendingUp}
              color="#10b981"
              progress={100}
              change={caixa ? 'Recebimentos' : 'Depois das deduções'}
              subtitle={caixa ? undefined : `Bruta ${brl(dre.receitaBruta)}`}
              periodLabel="No período"
            />
            <TauzeStatCard
              label={caixa ? 'Saídas' : 'Custos e despesas'}
              value={brl(caixa ? dre.despesas : dre.custos + dre.despesas)}
              icon={Receipt}
              color="#ef4444"
              progress={100}
              change={
                caixa
                  ? 'Pagamentos e parcelas'
                  : `Custos ${brl(dre.custos)} · despesas ${brl(dre.despesas)}`
              }
              periodLabel="No período"
            />
            <TauzeStatCard
              label={caixa ? 'Variação do caixa' : 'Resultado'}
              value={brl(dre.resultado)}
              icon={Wallet}
              color={dre.resultado < 0 ? '#ef4444' : '#3b82f6'}
              progress={100}
              change={caixa ? 'Entradas − saídas' : 'Receita − custos e despesas'}
              periodLabel="No período"
            />
            <TauzeStatCard
              label={caixa ? 'Sobra sobre as entradas' : 'Margem'}
              value={dre.margemPct === null ? '---' : `${dre.margemPct.toLocaleString('pt-BR')}%`}
              icon={Percent}
              color={dre.resultado < 0 ? '#ef4444' : '#8b5cf6'}
              progress={Math.min(100, Math.max(0, dre.margemPct ?? 0))}
              isEmpty={dre.margemPct === null}
              change={
                dre.margemPct === null
                  ? 'Sem receita no período'
                  : caixa
                    ? 'Variação ÷ entradas'
                    : 'Resultado ÷ receita líquida'
              }
              trend="neutral"
              periodLabel="No período"
            />
          </div>
        </>
      )}

      <div className="tauze-controls-row">
        <div className="barra-campo" style={{ minWidth: 290 }}>
          <span>Período</span>
          <SearchableSelect
            value={periodo}
            onChange={(v: string) => mudaPeriodo(v as PeriodoDre)}
            options={PERIODOS}
          />
        </div>
        {periodo === 'personalizado' && (
          <>
            <div className="barra-campo">
              <span>De</span>
              <input
                aria-label="De"
                type="date"
                className="tauze-input"
                value={inicio}
                onChange={(e) => setDatas({ ...datas, inicio: e.target.value })}
              />
            </div>
            <div className="barra-campo">
              <span>Até</span>
              <input
                aria-label="Até"
                type="date"
                className="tauze-input"
                value={fim}
                onChange={(e) => setDatas({ ...datas, fim: e.target.value })}
              />
            </div>
          </>
        )}
        <div className="barra-campo" style={{ minWidth: 310 }}>
          <span>Forma de apurar</span>
          <SearchableSelect
            value={regime}
            onChange={(v: string) => setRegime(v as RegimeDre)}
            options={[
              { value: 'COMPETENCIA', label: 'Competência (quando aconteceu)' },
              { value: 'CAIXA', label: 'Caixa (quando foi pago)' },
            ]}
          />
        </div>
        <div className="barra-campo" style={{ minWidth: 290 }}>
          <span>Centro de custo</span>
          <SearchableSelect
            value={centro}
            onChange={(v: string) => setCentro(v)}
            options={[{ value: '', label: 'Todos' }, ...opcoesCentro]}
          />
        </div>
        <div className="barra-folga" />
        <button
          type="button"
          className="icon-btn-secondary"
          title="Exportar"
          onClick={exportar}
          disabled={!dre || vazio}
        >
          <FileText size={20} />
        </button>
      </div>

      {!periodoValido && (
        <p style={{ fontSize: 13, color: '#e11d48' }}>
          Escolha a data inicial e a final; a final não pode vir antes da inicial.
        </p>
      )}
      {error && (
        <p style={{ fontSize: 13, color: '#e11d48' }}>
          Não foi possível montar o DRE: {traduzirErroFinanceiro(error)}
        </p>
      )}

      {economicoFalhou && !caixa && (
        <p role="alert" style={{ fontSize: 13, color: '#b45309' }}>
          Atenção: este DRE está incompleto. Não foi possível calcular a depreciação das máquinas e
          a variação do valor do rebanho. Atualize a página antes de usar o resultado.
        </p>
      )}

      {dre && !error && (
        <>
          {avisoOrigem && !caixa && (
            <p role="status" style={{ fontSize: 13, color: '#b45309', margin: '0 0 16px' }}>
              Atenção: {avisoOrigem} Informe o valor na ficha de cada animal, em Origem.
            </p>
          )}

          {dre.qtdSemCategoria > 0 && (
            <div
              style={{
                display: 'flex',
                gap: 10,
                alignItems: 'center',
                padding: '12px 16px',
                margin: '0 0 16px',
                borderRadius: 12,
                border: '1px solid rgba(245, 158, 11, 0.4)',
                background: 'rgba(245, 158, 11, 0.08)',
                fontSize: 13,
              }}
            >
              <AlertTriangle size={18} color="#d97706" />
              <span>
                {caixa
                  ? 'Há pagamentos ou recebimentos de títulos sem categoria neste período.'
                  : concordar(
                      `${dre.qtdSemCategoria} lançamento(s) sem categoria neste período.`
                    )}{' '}
                Classifique para aparecerem na linha certa e com a natureza no LCDPR.
              </span>
              <button
                type="button"
                className="glass-btn secondary"
                style={{ marginLeft: 'auto' }}
                onClick={() => setClassificar(true)}
              >
                Classificar
              </button>
            </div>
          )}

          <div className="glass-card" style={{ padding: 0, overflowX: 'auto' }}>
            {isLoading ? (
              <div style={{ padding: 24, fontSize: 13 }}>Somando os lançamentos...</div>
            ) : vazio ? (
              <div style={{ padding: 24, fontSize: 13, color: 'hsl(var(--text-muted))' }}>
                Nada lançado neste período. Mude as datas ou confira se a fazenda certa está
                selecionada.
              </div>
            ) : (
              <table className="tabela-quadro">
                <thead>
                  <tr style={{ textAlign: 'right', color: 'hsl(var(--text-muted))', fontSize: 12 }}>
                    <th style={{ textAlign: 'left', padding: '12px 16px', minWidth: 260 }}>
                      Linha
                    </th>
                    {!umMes &&
                      dre.meses.map((m) => (
                        <th key={m} style={{ padding: '12px 8px', whiteSpace: 'nowrap' }}>
                          {rotuloMes(m)}
                        </th>
                      ))}
                    <th style={{ padding: '12px 16px' }}>Total</th>
                    <th style={{ padding: '12px 16px', whiteSpace: 'nowrap' }}>
                      % da receita líquida
                    </th>
                  </tr>
                </thead>
                <tbody>
                  {dre.linhas.map((l) => (
                    <tr key={l.id} style={estiloLinha(l)}>
                      <td style={{ padding: `9px 16px 9px ${l.nivel === 'item' ? 34 : 16}px` }}>
                        {l.linha}
                        {l.nivel === 'info' && (
                          <span style={{ fontSize: 11 }}> — não entra no resultado</span>
                        )}
                      </td>
                      {!umMes &&
                        l.porMes.map((v, i) => (
                          <td
                            key={dre.meses[i]}
                            style={{
                              textAlign: 'right',
                              padding: '9px 8px',
                              whiteSpace: 'nowrap',
                              color: l.nivel === 'total' && v < 0 ? '#e11d48' : undefined,
                            }}
                          >
                            {num(v)}
                          </td>
                        ))}
                      <td
                        style={{
                          textAlign: 'right',
                          padding: '9px 16px',
                          whiteSpace: 'nowrap',
                          color: l.nivel === 'total' && l.valor < 0 ? '#e11d48' : undefined,
                        }}
                      >
                        {num(l.valor)}
                      </td>
                      <td style={{ textAlign: 'right', padding: '9px 16px' }}>
                        {l.pct === null ? '' : `${l.pct.toLocaleString('pt-BR')}%`}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </div>

          <p style={{ margin: '12px 4px 0', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            {caixa
              ? 'Compras de gado e de insumo aparecem inteiras no mês em que foram pagas.'
              : 'A depreciação das máquinas (em cada mês, a maior entre o uso medido e o tempo, pela vida útil do cadastro) e a variação do valor do rebanho que continua na fazenda (peso × rendimento de carcaça da fazenda — 52% se não configurado — ÷ 15 × @ do boi gordo, pela sua cotação ou, sem ela, a CEPEA; vaca de corte com 12% de deságio e bezerro por cabeça quando há cotação; matrizes e touros entram, a preço de vaca e de boi) ficam abaixo do resultado, como estimativa: não entram no resultado do período nem são lucro realizado. Os juros de financiamento são os gravados em cada parcela do contrato (contrato antigo, sem essa separação, aparece como "estimado" pela média). Para o insumo entrar no custo certo, lance a compra pela nota de entrada.'}
          </p>
          {!caixa && periodoValido && (
            <DreConciliacaoLotes
              tenantId={activeTenantId || ''}
              fazendaId={activeFarmId || null}
              inicio={inicio}
              fim={fim}
            />
          )}
          <ResultadoPorCentro inicio={inicio} fim={fim} />
        </>
      )}

      <SemCategoriaPanel
        aberto={classificar}
        // no caixa, o título pago no período pode ter sido emitido bem antes
        inicio={caixa ? '2000-01-01' : inicio}
        fim={fim}
        onClose={() => setClassificar(false)}
      />
    </div>
  );
};
