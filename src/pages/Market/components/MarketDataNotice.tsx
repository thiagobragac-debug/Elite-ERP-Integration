import React from 'react';
import { AlertCircle } from 'lucide-react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { acharLacunas, dataBR } from '../../../lib/marketIndicators';

interface MarketDataNoticeProps {
  /** Datas (YYYY-MM-DD) das cotações exibidas. */
  datas: string[];
  /** Primeiro dia do período pedido; sem ele, só buracos entre cotações contam. */
  inicio?: string;
  /** Último dia considerado (padrão: hoje). */
  fim?: string;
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
 * Avisa quando a ÚLTIMA execução da coleta automática do CEPEA falhou (total ou parcial).
 * Uma execução posterior bem-sucedida (ou "nada a fazer") apaga o aviso sozinha.
 */
const AvisoFalhaColeta: React.FC = () => {
  const { data: ultima } = useQuery({
    queryKey: ['market_import_ultima_execucao'],
    staleTime: 5 * 60 * 1000,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('market_import_logs')
        .select('executed_at, status, indicators_ok, indicators_failed')
        .eq('job_name', 'cepea-widget-scraper')
        .order('executed_at', { ascending: false })
        .limit(1);
      if (error || !data || data.length === 0) {
        return null;
      }
      const idadeDias = (Date.now() - new Date(data[0].executed_at ?? 0).getTime()) / 86_400_000;
      return { ...data[0], idadeDias };
    },
  });

  if (!ultima || !ultima.executed_at) {
    return null;
  }
  const falhou = ultima.status === 'error' || ultima.status === 'partial';
  if (!falhou || ultima.idadeDias > DIAS_AVISO_FALHA) {
    return null;
  }

  const quando = new Date(ultima.executed_at).toLocaleString('pt-BR', {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });
  const total = Number(ultima.indicators_ok ?? 0) + Number(ultima.indicators_failed ?? 0);

  return (
    <div role="alert" style={{ ...caixaAviso, background: '#ef444414' }}>
      <AlertCircle size={16} color="#dc2626" style={{ flex: 'none' }} />
      <span>
        A coleta automática do CEPEA <strong>falhou em {quando}</strong>
        {total > 0 ? ` (${ultima.indicators_failed} de ${total} indicadores)` : ''}. As cotações
        podem estar desatualizadas; a coleta tenta de novo no próximo horário.
      </span>
    </div>
  );
};

/**
 * Avisos discretos sobre a qualidade dos dados: falha na coleta automática e buracos na série,
 * para ninguém ler uma "média de 30 dias" feita com um único ponto.
 */
export const MarketDataNotice: React.FC<MarketDataNoticeProps> = ({ datas, inicio, fim }) => {
  const lacunas = acharLacunas(datas, { inicio, fim });
  const maior = lacunas.length > 0 ? [...lacunas].sort((a, b) => b.dias - a.dias)[0] : null;
  const restantes = lacunas.length - 1;

  return (
    <>
      <AvisoFalhaColeta />
      {maior && (
        <div role="status" style={caixaAviso}>
          <AlertCircle size={16} color="#d97706" style={{ flex: 'none' }} />
          <span>
            Sem cotações de <strong>{dataBR(maior.de)}</strong> a{' '}
            <strong>{dataBR(maior.ate)}</strong> ({maior.dias} dias)
            {restantes > 0 ? ` e mais ${restantes} intervalo${restantes > 1 ? 's' : ''}` : ''}.
            Médias, máximas e variações consideram só os dias coletados.
          </span>
        </div>
      )}
    </>
  );
};
