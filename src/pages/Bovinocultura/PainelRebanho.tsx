import React, { useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { PermissionGuard } from '../../components/Guards/PermissionGuard';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { planoInclui } from '../../utils/menuAcesso';
import { getTodayStr } from '../../utils/date';
import { LivestockDashboard } from './LivestockDashboard';
import { RebanhoEvolucao } from './RebanhoEvolucao';
import { RebanhoIndicadores } from './RebanhoIndicadores';
import { SeletorDeCriacao } from './components/SeletorDeCriacao';
import type { Periodo } from './components/partesDoPainel';

/** Cada aba mantém a permissão e a exigência de plano que tinha quando era uma tela separada. */
const ABAS = [
  {
    id: 'geral',
    rotulo: 'Visão geral',
    frase: 'Como está o rebanho hoje: animais, ganho de peso, manejos e custos.',
    permissao: 'bovinocultura_dashboard',
    plano: 'Bovinocultura:Intelligence Hub',
  },
  {
    id: 'evolucao',
    rotulo: 'Evolução',
    frase: 'Quantas cabeças havia, quantas entraram, saíram e ficaram, por sexo e idade.',
    permissao: 'bovinocultura_animais',
    plano: 'Bovinocultura:Animais',
  },
  {
    id: 'indicadores',
    rotulo: 'Indicadores',
    frase: 'Mortalidade, desfrute, lotação e arrobas produzidas no período.',
    permissao: 'bovinocultura_dashboard',
    plano: 'Bovinocultura:Intelligence Hub',
  },
] as const;

/** Painel do rebanho: visão geral, evolução e indicadores numa tela só (?aba=evolucao abre direto na aba). */
export const PainelRebanho: React.FC = () => {
  const [params, setParams] = useSearchParams();
  const { can } = usePermissions();
  const { tenant } = useTenant();
  const [lugarDasAcoes, setLugarDasAcoes] = useState<HTMLElement | null>(null);
  const [periodo, setPeriodo] = useState<Periodo>(() => ({
    ini: `${getTodayStr().slice(0, 4)}-01-01`,
    fim: getTodayStr(),
  }));

  const liberadas = ABAS.filter((a) => can(a.permissao, 'read') && planoInclui(tenant, a.plano));
  const atual = liberadas.find((a) => a.id === params.get('aba')) ?? liberadas[0];
  if (!atual) {
    // sem nenhuma aba: a mesma mensagem de acesso das outras telas
    return <PermissionGuard permission="bovinocultura_dashboard">{null}</PermissionGuard>;
  }

  const abas = (
    <div className="tauze-tab-group">
      {liberadas.map((a) => (
        <button
          key={a.id}
          type="button"
          className={`tauze-tab-item ${a.id === atual.id ? 'active' : ''}`}
          aria-pressed={a.id === atual.id}
          onClick={() => setParams(a.id === 'geral' ? {} : { aba: a.id }, { replace: true })}
        >
          {a.rotulo}
        </button>
      ))}
    </div>
  );
  const daAba = { abas, lugarDasAcoes };
  const comPeriodo = { ...daAba, periodo, aoMudarPeriodo: setPeriodo };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <Breadcrumb
          paths={[{ label: 'Rebanho', href: '/rebanho/dashboard' }, { label: 'Painel' }]}
        />
        <h1 className="page-title">Painel do rebanho</h1>
        <p className="page-subtitle">{atual.frase}</p>
        <div className="page-actions" ref={setLugarDasAcoes} />
      </header>
      <SeletorDeCriacao />

      {atual.id === 'geral' && <LivestockDashboard {...daAba} />}
      {atual.id === 'evolucao' && <RebanhoEvolucao {...comPeriodo} />}
      {atual.id === 'indicadores' && <RebanhoIndicadores {...comPeriodo} />}
    </div>
  );
};

export default PainelRebanho;
