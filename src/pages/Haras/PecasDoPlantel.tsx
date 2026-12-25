import React from 'react';
import { FileText, GitBranch, HeartPulse, type LucideIcon } from 'lucide-react';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { IconeHaras } from '../../components/Sidebar/IconeHaras';
import { useUsoDosAnimais } from '../../hooks/useLimiteAnimais';
import type { PapelNoPlantel } from '../../utils/haras';
import type { ResumoDoPlantel } from './usePlantel';

/** "saidas" fica por último: quem foi vendido ou morreu continua com a ficha guardada. */
export type AbaDoPlantel = Exclude<PapelNoPlantel, 'outro'> | 'todos' | 'saidas';

const ABAS: { id: AbaDoPlantel; nome: string }[] = [
  { id: 'todos', nome: 'Todos' },
  { id: 'garanhao', nome: 'Garanhões' },
  { id: 'doadora', nome: 'Doadoras' },
  { id: 'matriz', nome: 'Matrizes' },
  { id: 'receptora', nome: 'Receptoras' },
  { id: 'potro', nome: 'Potros' },
  { id: 'lida', nome: 'Lida' },
  { id: 'saidas', nome: 'Saídas' },
];

export const AbasDoPlantel: React.FC<{
  valor: AbaDoPlantel;
  resumo?: ResumoDoPlantel;
  aoMudar: (aba: AbaDoPlantel) => void;
}> = ({ valor, resumo, aoMudar }) => (
  <div className="tauze-tab-group abas-do-plantel" role="group" aria-label="Papel no plantel">
    {ABAS.map(({ id, nome }) => {
      const quantidade =
        !resumo || id === 'saidas'
          ? null
          : id === 'todos'
            ? resumo.total
            : (resumo.papeis[id] ?? 0);
      return (
        <button
          key={id}
          type="button"
          className={`tauze-tab-item ${valor === id ? 'active' : ''}`}
          aria-pressed={valor === id}
          onClick={() => aoMudar(id)}
        >
          {nome}
          {quantidade !== null && ` ${quantidade.toLocaleString('pt-BR')}`}
        </button>
      );
    })}
  </div>
);

export const IndicadoresDoPlantel: React.FC<{ resumo?: ResumoDoPlantel; falhou: boolean }> = ({
  resumo,
  falhou,
}) => {
  const { linhas } = useUsoDosAnimais();
  const limite = linhas.find((l) => l.criacao === 'haras')?.limite ?? 0;
  if (!resumo && !falhou) {
    return (
      <div className="next-gen-kpi-grid">
        {[0, 1, 2, 3].map((i) => (
          <KPISkeleton key={i} />
        ))}
      </div>
    );
  }
  const n = (v?: number) => (v === undefined ? '---' : v.toLocaleString('pt-BR'));
  const deCriacao = resumo ? `de ${n(resumo.criacao)} da criação` : 'Não carregou';
  return (
    <div className="next-gen-kpi-grid">
      <TauzeStatCard
        label="Animais de criação"
        value={n(resumo?.criacao)}
        change={
          !resumo
            ? 'Não carregou'
            : limite > 0
              ? `${n(limite)} no adicional do Haras`
              : 'Sem limite'
        }
        icon={IconeHaras as unknown as LucideIcon}
        color="#166534"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Com registro"
        value={n(resumo?.registrados)}
        change={deCriacao}
        icon={FileText}
        color="#1d4ed8"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Éguas prenhes"
        value={n(resumo?.prenhes)}
        change={resumo ? `de ${n(resumo.eguas)} em reprodução` : 'Não carregou'}
        icon={HeartPulse}
        color="#b45309"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Com pai e mãe"
        value={n(resumo?.com_pais)}
        change={deCriacao}
        icon={GitBranch}
        color="#7c3aed"
        periodLabel="Sem histórico"
      />
    </div>
  );
};
