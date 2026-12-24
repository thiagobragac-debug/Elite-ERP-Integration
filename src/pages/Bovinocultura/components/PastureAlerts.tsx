import { concordar, quantos } from '../../../lib/concordar';
import React from 'react';
import { AlertTriangle } from 'lucide-react';
import {
  PASTURE_STATUS,
  PRESSAO_LIMITE_PCT,
  capacidadeTotalUA,
  carenciaDoPasto,
  diasDesdeData,
  normalizePastureStatus,
} from '../../../constants/livestock';
import {
  calendarioRotacao,
  capacidadeNaEstacaoUA,
  degradacaoInfo,
  degradacaoPedeIntervencao,
  estacaoDoAno,
  ocupacaoReal,
  type ParametrosSeca,
} from '../../../utils/pastagem';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';

interface PastureAlert {
  key: string;
  titulo: string;
  itens: { id: string; nome: string; detalhe: string }[];
}

const CARENCIA_LIBERA_EM_DIAS = 3;
const um = (n: number) => n.toFixed(1).replace('.', ',');

/**
 * Alertas operacionais derivados dos pastos já carregados (sem consulta extra):
 * superlotação, carência terminando, adubação vencida e pasto em descanso/reforma com animais.
 */
export function buildPastureAlerts(
  pastures: any[],
  hoje: Date = new Date(),
  seca: ParametrosSeca & { carenciaAdubacaoDias?: number } = {}
): PastureAlert[] {
  const estacao = estacaoDoAno(hoje, seca);
  const acimaDaSeca: PastureAlert['itens'] = [];
  const degradados: PastureAlert['itens'] = [];
  const trocaPiquete: PastureAlert['itens'] = [];
  const passouPrazo: PastureAlert['itens'] = [];
  const descansoCumprido: PastureAlert['itens'] = [];
  const superlotados: PastureAlert['itens'] = [];
  const carenciaFim: PastureAlert['itens'] = [];
  const adubacao: PastureAlert['itens'] = [];
  const descansoComGado: PastureAlert['itens'] = [];
  const reformaComGado: PastureAlert['itens'] = [];

  for (const p of pastures) {
    const status = normalizePastureStatus(p.status || '');
    const cabecas = Number(p.cabecas_alocadas) || 0;
    const ua = Number(p.ua_alocada) || 0;
    const base = { id: String(p.id), nome: String(p.nome) };

    const maxUa = capacidadeTotalUA(p.area, p.capacidade_ua);
    if (maxUa > 0 && (ua / maxUa) * 100 > PRESSAO_LIMITE_PCT) {
      superlotados.push({ ...base, detalhe: `${um(ua)} / ${um(maxUa)} UA` });
    }

    const maxSeca = capacidadeNaEstacaoUA(p, 'seca', seca);
    const superlotado = maxUa > 0 && (ua / maxUa) * 100 > PRESSAO_LIMITE_PCT;
    if (estacao === 'seca' && !superlotado && maxSeca > 0 && ua > maxSeca) {
      acimaDaSeca.push({
        ...base,
        detalhe: `${um(ua)} UA para ${um(maxSeca)} UA sustentáveis na seca`,
      });
    }

    if (degradacaoPedeIntervencao(p.nivel_degradacao) && status !== PASTURE_STATUS.RENOVATION) {
      degradados.push({
        ...base,
        detalhe: `degradação ${degradacaoInfo(p.nivel_degradacao)?.label.toLowerCase()}`,
      });
    }

    const ocup = ocupacaoReal({ ...p, cabecas });
    if (ocup.passouDoAlvo) {
      passouPrazo.push({
        ...base,
        detalhe: `ocupado há ${quantos(ocup.dias, 'dia', 'dias')} (alvo ${ocup.alvo})`,
      });
    }
    if (ocup.prontoParaEntrar) {
      descansoCumprido.push({
        ...base,
        detalhe: `descanso de ${ocup.dias} dias cumprido (alvo ${ocup.alvo})`,
      });
    }

    // Calendário teórico só quando não há movimentação registrada para medir.
    const rot = ocup.situacao === 'sem_registro' ? calendarioRotacao(p, hoje) : null;
    if (rot && cabecas > 0 && (rot.diaNoPiquete === 0 || rot.diasParaTroca === 1)) {
      trocaPiquete.push({
        ...base,
        detalhe:
          rot.diaNoPiquete === 0
            ? `mover o gado para o piquete ${rot.piqueteAtual}/${rot.totalPiquetes} hoje`
            : `troca amanhã (piquete ${rot.piqueteAtual}/${rot.totalPiquetes})`,
      });
    }

    const carencia = carenciaDoPasto(p, hoje, seca.carenciaAdubacaoDias);
    if (carencia.ativa && carencia.diasRestantes <= CARENCIA_LIBERA_EM_DIAS) {
      carenciaFim.push({
        ...base,
        detalhe: concordar(`libera em ${carencia.diasRestantes} dia(s)`),
      });
    }

    const dias = diasDesdeData(p.data_ultima_fertilizacao);
    // REB-33: só avisa re-adubação quando o pasto tem intervalo próprio configurado
    const intervalo = Number((p as any).intervalo_adubacao_dias) || 0;
    if (
      status !== PASTURE_STATUS.RENOVATION &&
      dias !== null &&
      intervalo > 0 &&
      dias > intervalo
    ) {
      adubacao.push({
        ...base,
        detalhe: `${quantos(dias, 'dia', 'dias')} sem adubação (intervalo de ${intervalo} d)`,
      });
    }

    if (status === PASTURE_STATUS.RESTING && cabecas > 0) {
      descansoComGado.push({ ...base, detalhe: concordar(`${cabecas} animal(is) dentro`) });
    }
    if (status === PASTURE_STATUS.RENOVATION && cabecas > 0) {
      reformaComGado.push({ ...base, detalhe: concordar(`${cabecas} animal(is) dentro`) });
    }
  }

  const alertas: PastureAlert[] = [
    { key: 'superlotacao', titulo: 'Superlotação', itens: superlotados },
    { key: 'acima-da-seca', titulo: 'Acima da capacidade da seca', itens: acimaDaSeca },
    { key: 'reforma-com-gado', titulo: 'Em reforma com animais', itens: reformaComGado },
    { key: 'passou-prazo', titulo: 'Ocupação acima do prazo', itens: passouPrazo },
    { key: 'descanso-cumprido', titulo: 'Descanso cumprido (pronto)', itens: descansoCumprido },
    { key: 'troca-piquete', titulo: 'Troca de piquete', itens: trocaPiquete },
    { key: 'degradacao', titulo: 'Degradação a tratar', itens: degradados },
    { key: 'descanso-com-gado', titulo: 'Em descanso com animais', itens: descansoComGado },
    { key: 'carencia-fim', titulo: 'Carência terminando', itens: carenciaFim },
    { key: 'adubacao', titulo: 'Adubação vencida', itens: adubacao },
  ];
  return alertas.filter((a) => a.itens.length > 0);
}

export const PastureAlerts: React.FC<{ pastures: any[] }> = ({ pastures }) => {
  const { mesSecaInicio, mesSecaFim, capacidadeSecaPct, carenciaAdubacaoDias } =
    useParametrosPecuaria();
  const alertas = React.useMemo(
    () =>
      buildPastureAlerts(pastures, new Date(), {
        mesSecaInicio,
        mesSecaFim,
        capacidadeSecaPct,
        carenciaAdubacaoDias,
      }),
    [pastures, mesSecaInicio, mesSecaFim, capacidadeSecaPct, carenciaAdubacaoDias]
  );
  if (alertas.length === 0) {
    return null;
  }

  return (
    <section
      aria-label="Alertas dos pastos"
      style={{
        margin: '0 0 16px',
        padding: '12px 16px',
        borderRadius: 12,
        border: '1px solid hsl(var(--border))',
        background: 'hsl(var(--bg-card))',
        display: 'flex',
        flexWrap: 'wrap',
        gap: 16,
      }}
    >
      {alertas.map((a) => (
        <div key={a.key} style={{ minWidth: 200, flex: '1 1 220px' }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 6,
              fontSize: 11,
              fontWeight: 800,
              color: '#d97706',
              marginBottom: 6,
            }}
          >
            <AlertTriangle size={12} aria-hidden="true" />
            {a.titulo} ({a.itens.length})
          </div>
          <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'grid', gap: 2 }}>
            {a.itens.slice(0, 4).map((i) => (
              <li key={i.id} style={{ fontSize: 12, color: 'hsl(var(--text-main))' }}>
                <strong>{i.nome}</strong>{' '}
                <span style={{ color: 'hsl(var(--text-muted))' }}>· {i.detalhe}</span>
              </li>
            ))}
            {a.itens.length > 4 && (
              <li style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                {concordar(`+${a.itens.length - 4} outro(s)`)}
              </li>
            )}
          </ul>
        </div>
      ))}
    </section>
  );
};
