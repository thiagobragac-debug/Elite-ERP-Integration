import React from 'react';
import { Baby, CalendarCheck, HeartPulse, Repeat } from 'lucide-react';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { rotuloDoMes } from '../../utils/historicoMensal';
import { getTodayStr } from '../../utils/date';
import { diaCurto, diasEntre, passoDaEgua } from '../../utils/haras';
import {
  useAcompanhamento,
  usePrenhezes,
  useResumoDaEstacao,
  type MesDaEstacao,
} from './useReproducaoDoHaras';

export type AbaDaReproducao = 'ACOMPANHAMENTO' | 'PRENHEZES' | 'ESTACAO';

const ABAS: [AbaDaReproducao, string][] = [
  ['ACOMPANHAMENTO', 'Acompanhamento'],
  ['PRENHEZES', 'Prenhezes'],
  ['ESTACAO', 'Estação de monta'],
];

/** Endereço antigo ou de outra tela (?tab=PARTOS) cai na parte que responde à mesma pergunta. */
export const abaDaReproducao = (tab: string | null): AbaDaReproducao =>
  tab === 'PARTOS' ? 'PRENHEZES' : (ABAS.find(([id]) => id === tab)?.[0] ?? 'ACOMPANHAMENTO');

export const AbasDaReproducao: React.FC<{
  valor: AbaDaReproducao;
  aoMudar: (aba: AbaDaReproducao) => void;
}> = ({ valor, aoMudar }) => (
  <div className="tauze-tab-group" role="group" aria-label="Partes da reprodução">
    {ABAS.map(([id, nome]) => (
      <button
        key={id}
        type="button"
        className={`tauze-tab-item ${valor === id ? 'active' : ''}`}
        aria-pressed={valor === id}
        onClick={() => aoMudar(id)}
      >
        {nome}
      </button>
    ))}
  </div>
);

const DIAS_DO_PARTO = 60;
const NAO_CARREGOU = 'Não foi possível carregar';
const decimal = (n: number) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
const taxa = (m: Pick<MesDaEstacao, 'cobertas' | 'prenhes'>) =>
  m.cobertas > 0 ? Math.round((100 * m.prenhes) / m.cobertas) : null;
const media = (m: Pick<MesDaEstacao, 'ciclos' | 'prenhezes'>) =>
  m.prenhezes > 0 ? m.ciclos / m.prenhezes : null;

export const IndicadoresDaReproducao: React.FC = () => {
  const hoje = getTodayStr();
  const acompanhamento = useAcompanhamento();
  const estacao = useResumoDaEstacao();
  const prenhezes = usePrenhezes();
  if (acompanhamento.isLoading || estacao.isLoading || prenhezes.isLoading) {
    return (
      <div className="next-gen-kpi-grid">
        {[0, 1, 2, 3].map((i) => (
          <KPISkeleton key={i} />
        ))}
      </div>
    );
  }
  const ativas = acompanhamento.data?.eguas.filter((e) => e.ativa);
  const paraHoje = ativas?.filter((e) => passoDaEgua(e, hoje)?.paraHoje).length;
  const e = estacao.data;
  const taxaAtual = e ? taxa(e) : null;
  const mediaAtual = e ? media(e) : null;
  const barras = (conta: (m: MesDaEstacao) => number | null) =>
    (e?.serie ?? []).map((m) => ({ value: conta(m), label: rotuloDoMes(m.mes) }));
  const partos = prenhezes.data
    ?.map((p) => p.parto_previsto)
    .filter((d): d is string => !!d && diasEntre(hoje, d) <= DIAS_DO_PARTO)
    .sort();

  return (
    <div className="next-gen-kpi-grid">
      <TauzeStatCard
        label="Éguas para hoje"
        value={paraHoje ?? '---'}
        change={ativas ? `de ${ativas.length} em acompanhamento` : NAO_CARREGOU}
        icon={CalendarCheck}
        color="#166534"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Prenhez na estação"
        value={taxaAtual === null ? '---' : `${taxaAtual}%`}
        change={
          !e
            ? NAO_CARREGOU
            : taxaAtual === null
              ? 'Sem coberturas na estação'
              : `${e.prenhes} ${e.prenhes === 1 ? 'prenhe' : 'prenhes'} de ${e.cobertas} ${e.cobertas === 1 ? 'coberta' : 'cobertas'}`
        }
        subtitle="A estação conta de 1º de julho a 30 de junho."
        icon={HeartPulse}
        color="#1d4ed8"
        sparkline={barras(taxa)}
        periodLabel="Mês a mês"
      />
      <TauzeStatCard
        label="Coberturas por prenhez"
        value={mediaAtual === null ? '---' : decimal(mediaAtual)}
        change={
          !e ? NAO_CARREGOU : mediaAtual === null ? 'Sem prenhez na estação' : 'média da estação'
        }
        subtitle="Conta cada cio coberto que já teve ultrassom ou nova cobertura."
        icon={Repeat}
        color="#b45309"
        sparkline={barras(media)}
        periodLabel="Mês a mês"
      />
      <TauzeStatCard
        label={`Partos em ${DIAS_DO_PARTO} dias`}
        value={partos ? partos.length : '---'}
        change={
          !partos
            ? NAO_CARREGOU
            : partos.length === 0
              ? 'Nenhum previsto'
              : `o primeiro em ${diaCurto(partos[0], hoje)}`
        }
        icon={Baby}
        color="#7c3aed"
        periodLabel="Sem histórico"
      />
    </div>
  );
};
