import React from 'react';
import {
  AlertTriangle,
  Baby,
  CalendarCheck,
  FlaskConical,
  HeartPulse,
  Repeat,
  Snowflake,
  Syringe,
} from 'lucide-react';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { rotuloDoMes } from '../../utils/historicoMensal';
import { getTodayStr } from '../../utils/date';
import {
  aptidaoDaReceptora,
  diaCurto,
  passoDaEgua,
  type EguaAcompanhada,
  type EguaPrenhe,
  type SemenDoHaras,
} from '../../utils/haras';
import { DIAS_DO_PARTO, partosPrevistos } from '../../utils/harasPainel';
import {
  useAcompanhamento,
  useEmbrioes,
  usePrenhezes,
  useResumoDaEstacao,
  useSemen,
  type MesDaEstacao,
} from './useReproducaoDoHaras';

export type AbaDaReproducao = 'ACOMPANHAMENTO' | 'PRENHEZES' | 'EMBRIOES' | 'SEMEN' | 'ESTACAO';

const ABAS: [AbaDaReproducao, string][] = [
  ['ACOMPANHAMENTO', 'Acompanhamento'],
  ['PRENHEZES', 'Prenhezes'],
  ['EMBRIOES', 'Embriões'],
  ['SEMEN', 'Sêmen'],
  ['ESTACAO', 'Estação de monta'],
];

/** Endereço antigo ou de outra tela (?tab=PARTOS) cai na parte que responde à mesma pergunta. */
export const abaDaReproducao = (tab: string | null): AbaDaReproducao =>
  tab === 'PARTOS' ? 'PRENHEZES' : (ABAS.find(([id]) => id === tab)?.[0] ?? 'ACOMPANHAMENTO');

/** Frase abaixo do título, conforme a parte aberta. */
export const RESUMO_DA_ABA: Partial<Record<AbaDaReproducao, string>> = {
  EMBRIOES: 'Da coleta ou da compra até a prenhez confirmada na receptora.',
  SEMEN: 'Doses guardadas, onde estão e quanto cada garanhão rendeu na estação.',
};

export const Celula: React.FC<{ principal: React.ReactNode; apoio?: string }> = ({
  principal,
  apoio,
}) => (
  <div className="haras-celula">
    <span>{principal}</span>
    {apoio && <span className="sub-meta">{apoio}</span>}
  </div>
);
export const Selo: React.FC<{ texto: string; tom: string }> = ({ texto, tom }) => (
  <span className={`status-pill selo-do-haras ${tom}`}>{texto}</span>
);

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

export const POUCAS_DOSES = 3;
export const NAO_CARREGOU = 'Não foi possível carregar';
const decimal = (n: number) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
const taxa = (m: Pick<MesDaEstacao, 'cobertas' | 'prenhes'>) =>
  m.cobertas > 0 ? Math.round((100 * m.prenhes) / m.cobertas) : null;
const media = (m: Pick<MesDaEstacao, 'ciclos' | 'prenhezes'>) =>
  m.prenhezes > 0 ? m.ciclos / m.prenhezes : null;

export const CartoesCarregando: React.FC = () => (
  <div className="next-gen-kpi-grid">
    {[0, 1, 2, 3].map((i) => (
      <KPISkeleton key={i} />
    ))}
  </div>
);
const plural = (n: number, um: string, varios: string) => (n === 1 ? um : varios);

/** Também abre o Painel do haras. `falha` diz por que não há número. */
export const CartaoEguasParaHoje: React.FC<{ eguas?: EguaAcompanhada[]; falha?: string }> = ({
  eguas,
  falha = NAO_CARREGOU,
}) => {
  const hoje = getTodayStr();
  const ativas = eguas?.filter((e) => e.ativa);
  return (
    <TauzeStatCard
      label="Éguas para hoje"
      value={ativas ? ativas.filter((e) => passoDaEgua(e, hoje)?.paraHoje).length : '---'}
      change={ativas ? `de ${ativas.length} em acompanhamento` : falha}
      icon={CalendarCheck}
      color="#166534"
      periodLabel="Sem histórico"
    />
  );
};

export const CartaoPartos: React.FC<{ prenhezes?: EguaPrenhe[]; falha?: string }> = ({
  prenhezes,
  falha = NAO_CARREGOU,
}) => {
  const hoje = getTodayStr();
  const partos = prenhezes && partosPrevistos(prenhezes, hoje);
  return (
    <TauzeStatCard
      label={`Partos em ${DIAS_DO_PARTO} dias`}
      value={partos ? partos.length : '---'}
      change={
        !partos
          ? falha
          : partos.length === 0
            ? 'Nenhum previsto'
            : `o primeiro em ${diaCurto(partos[0].parto_previsto, hoje)}`
      }
      icon={Baby}
      color="#7c3aed"
      periodLabel="Sem histórico"
    />
  );
};

const IndicadoresDasEguas: React.FC = () => {
  const acompanhamento = useAcompanhamento();
  const estacao = useResumoDaEstacao();
  const prenhezes = usePrenhezes();
  if (acompanhamento.isLoading || estacao.isLoading || prenhezes.isLoading) {
    return <CartoesCarregando />;
  }
  const e = estacao.data;
  const taxaAtual = e ? taxa(e) : null;
  const mediaAtual = e ? media(e) : null;
  const barras = (conta: (m: MesDaEstacao) => number | null) =>
    (e?.serie ?? []).map((m) => ({ value: conta(m), label: rotuloDoMes(m.mes) }));

  return (
    <div className="next-gen-kpi-grid">
      <CartaoEguasParaHoje eguas={acompanhamento.data?.eguas} />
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
        subtitle="A estação conta de 1º de julho a 30 de junho. Coleta e transferência de embrião contam na aba Embriões."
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
      <CartaoPartos prenhezes={prenhezes.data} />
    </div>
  );
};

const IndicadoresDosEmbrioes: React.FC = () => {
  const hoje = getTodayStr();
  const { data, isLoading } = useEmbrioes();
  if (isLoading) {
    return <CartoesCarregando />;
  }
  const r = data?.resumo;
  const taxaDe = r && r.examinados > 0 ? Math.round((100 * r.confirmados) / r.examinados) : null;
  const prontas = data?.receptoras.filter((x) => aptidaoDaReceptora(x, hoje).nivel === 'pronta');
  return (
    <div className="next-gen-kpi-grid">
      <TauzeStatCard
        label="Coletas na estação"
        value={r ? r.coletas : '---'}
        change={
          !r
            ? NAO_CARREGOU
            : r.coletas === 0
              ? 'Nenhuma coleta ainda'
              : `${r.com_embriao} com embrião`
        }
        subtitle="A estação conta de 1º de julho a 30 de junho."
        icon={FlaskConical}
        color="#166534"
        sparkline={(data?.serie ?? []).map((m) => ({
          value: m.coletas,
          label: rotuloDoMes(m.mes),
        }))}
        periodLabel="Mês a mês"
      />
      <TauzeStatCard
        label="Transferidos"
        value={r ? r.transferidos : '---'}
        change={
          !r
            ? NAO_CARREGOU
            : r.congelados === 0
              ? 'Nenhum congelado'
              : `${r.congelados} ${plural(r.congelados, 'embrião congelado', 'embriões congelados')}`
        }
        icon={Repeat}
        color="#1d4ed8"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Prenhez confirmada"
        value={taxaDe === null ? '---' : `${taxaDe}%`}
        change={
          !r
            ? NAO_CARREGOU
            : taxaDe === null
              ? 'Sem ultrassom depois da transferência'
              : `${r.confirmados} de ${r.examinados} com ultrassom`
        }
        icon={HeartPulse}
        color="#7c3aed"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Receptoras prontas"
        value={prontas ? prontas.length : '---'}
        change={
          !data
            ? NAO_CARREGOU
            : data.receptoras.length === 0
              ? 'Nenhuma receptora no plantel'
              : `de ${data.receptoras.length} no plantel`
        }
        subtitle="Entre o 4º e o 8º dia depois da ovulação, com 30 meses ou mais."
        icon={CalendarCheck}
        color="#b45309"
        periodLabel="Sem histórico"
      />
    </div>
  );
};

const IndicadoresDoSemen: React.FC = () => {
  const { data, isLoading } = useSemen();
  if (isLoading) {
    return <CartoesCarregando />;
  }
  const soma = (conta: (s: SemenDoHaras) => number) => data?.reduce((t, s) => t + conta(s), 0) ?? 0;
  const doses = soma((s) => s.doses);
  const comDoses = data?.filter((s) => s.doses > 0) ?? [];
  const garanhoes = new Set(comDoses.map((s) => s.garanhao_nome ?? s.nome)).size;
  const acabando = comDoses.filter((s) => s.doses <= POUCAS_DOSES).length;
  const usos = soma((s) => s.usos);
  const comResultado = soma((s) => s.com_resultado);
  return (
    <div className="next-gen-kpi-grid">
      <TauzeStatCard
        label="Doses guardadas"
        value={data ? doses.toLocaleString('pt-BR') : '---'}
        change={
          !data
            ? NAO_CARREGOU
            : garanhoes === 0
              ? 'Nenhuma dose no estoque'
              : `de ${garanhoes} ${plural(garanhoes, 'garanhão', 'garanhões')}`
        }
        icon={Snowflake}
        color="#1d4ed8"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Acabando"
        value={data ? acabando : '---'}
        change={data ? `com até ${POUCAS_DOSES} doses` : NAO_CARREGOU}
        icon={AlertTriangle}
        color="#b45309"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Inseminações"
        value={data ? usos : '---'}
        change={data ? 'com sêmen do estoque, na estação' : NAO_CARREGOU}
        subtitle="A estação conta de 1º de julho a 30 de junho."
        icon={Syringe}
        color="#166534"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Aproveitamento"
        value={
          comResultado > 0 ? `${Math.round((100 * soma((s) => s.acertos)) / comResultado)}%` : '---'
        }
        change={
          !data
            ? NAO_CARREGOU
            : comResultado === 0
              ? 'Sem resultado na estação'
              : `${soma((s) => s.acertos)} de ${comResultado} com prenhez ou embrião`
        }
        icon={HeartPulse}
        color="#7c3aed"
        periodLabel="Sem histórico"
      />
    </div>
  );
};

export const IndicadoresDaReproducao: React.FC<{ aba: AbaDaReproducao }> = ({ aba }) =>
  aba === 'EMBRIOES' ? (
    <IndicadoresDosEmbrioes />
  ) : aba === 'SEMEN' ? (
    <IndicadoresDoSemen />
  ) : (
    <IndicadoresDasEguas />
  );
