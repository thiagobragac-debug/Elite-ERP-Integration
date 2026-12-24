import { quantos } from '../../../lib/concordar';
import React from 'react';
import { AlertCircle } from 'lucide-react';
import { useUltimaColeta } from '../../../hooks/useMercado';
import {
  LIMITE_COTACAO_VELHA_DIAS,
  acharLacunas,
  dataBR,
  diasDesde,
} from '../../../lib/marketIndicators';

interface MarketDataNoticeProps {
  /** Datas (YYYY-MM-DD) das cotações exibidas. */
  datas: string[];
  /** Primeiro dia do período pedido; sem ele, só buracos entre cotações contam. */
  inicio?: string;
  /** Último dia considerado (padrão: hoje). */
  fim?: string;
  /** Indicadores que a tela mostra: o aviso de atraso olha só para eles (padrão: boi gordo). */
  indicadores?: string[];
  /** A série exibida são os preços do próprio cliente: a coleta automática não interessa. */
  doCliente?: boolean;
}

const caixaAviso: React.CSSProperties = {
  display: 'flex',
  alignItems: 'center',
  gap: 10,
  margin: '0 0 20px',
  padding: '10px 14px',
  borderRadius: 10,
  background: '#f59e0b14',
  color: 'hsl(var(--text-main))',
  fontSize: '0.85rem',
};

/** Quantos dias uma falha de coleta continua sendo avisada. */
const DIAS_AVISO_FALHA = 3;

/**
 * Avisa, no mesmo dia, que a cotação esperada não entrou (MER-05). Compara a data mais recente do
 * indicador com o último dia útil que já deveria estar publicado; não depende de a coleta ter registrado erro.
 */
const AvisoColeta: React.FC<{ indicadores: string[] }> = ({ indicadores }) => {
  const { data: ultima } = useUltimaColeta();
  if (!ultima) {
    return null;
  }
  if (!ultima.coleta_ativa) {
    return (
      <div role="status" style={{ ...caixaAviso, background: 'hsl(var(--border) / 0.35)' }}>
        <AlertCircle size={16} style={{ flex: 'none' }} />
        <span>
          A cotação automática está desligada. Os gráficos e alertas usam os preços que a sua equipe
          lança em <strong>Minhas cotações</strong>.
        </span>
      </div>
    );
  }

  const esperado = ultima.dia_util_esperado;
  const maisAntiga =
    indicadores
      .map((i) => ultima.datas?.[i])
      .filter((d): d is string => !!d)
      .sort()[0] ?? null;
  if (esperado && maisAntiga && maisAntiga < esperado) {
    const velha = (diasDesde(maisAntiga) ?? 0) > LIMITE_COTACAO_VELHA_DIAS;
    return (
      <div role="alert" style={velha ? { ...caixaAviso, background: '#ef444414' } : caixaAviso}>
        <AlertCircle size={16} color={velha ? '#dc2626' : '#d97706'} style={{ flex: 'none' }} />
        <span>
          Cotação de <strong>{dataBR(maisAntiga)}</strong>
          {velha ? ', desatualizada' : ''} (a de <strong>{dataBR(esperado)}</strong> ainda não foi
          publicada ou coletada).
        </span>
      </div>
    );
  }

  const falhou = ultima.status === 'error' || ultima.status === 'partial';
  const idadeDias = diasDesde(ultima.executed_at) ?? Infinity;
  if (!falhou || idadeDias > DIAS_AVISO_FALHA) {
    return null;
  }
  const quando = new Date(ultima.executed_at!).toLocaleString('pt-BR', {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });
  return (
    <div role="alert" style={caixaAviso}>
      <AlertCircle size={16} color="#d97706" style={{ flex: 'none' }} />
      <span>
        A coleta automática de {quando} não trouxe todos os indicadores. Os desta tela estão em dia;
        a coleta tenta de novo no próximo horário.
      </span>
    </div>
  );
};

/**
 * Avisos discretos sobre a qualidade dos dados: cotação do dia que não entrou e buracos na série,
 * para ninguém ler uma "média de 30 dias" feita com um único ponto.
 */
export const MarketDataNotice: React.FC<MarketDataNoticeProps> = ({
  datas,
  inicio,
  fim,
  indicadores = ['boi_gordo_cepea'],
  doCliente = false,
}) => {
  // preço do cliente é lançado quando ele quer: dia sem lançamento não é falha
  const lacunas = doCliente ? [] : acharLacunas(datas, { inicio, fim });
  const maior = lacunas.length > 0 ? [...lacunas].sort((a, b) => b.dias - a.dias)[0] : null;
  const restantes = lacunas.length - 1;

  return (
    <>
      {!doCliente && <AvisoColeta indicadores={indicadores} />}
      {maior && (
        <div role="status" style={caixaAviso}>
          <AlertCircle size={16} color="#d97706" style={{ flex: 'none' }} />
          <span>
            Sem cotações de <strong>{dataBR(maior.de)}</strong> a{' '}
            <strong>{dataBR(maior.ate)}</strong> ({quantos(maior.dias, 'dia', 'dias')})
            {restantes > 0 ? ` e mais ${restantes} intervalo${restantes > 1 ? 's' : ''}` : ''}.
            Médias, máximas e variações consideram só os dias coletados.
          </span>
        </div>
      )}
    </>
  );
};
