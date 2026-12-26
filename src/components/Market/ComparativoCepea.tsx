import React from 'react';
import { useBoiGordoCepea } from '../../hooks/useMarketData';
import { usaMetasDoGado } from '../../constants/especies';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import {
  compararComCepea,
  dataBR,
  formatarCotacao,
  sufixoCotacaoVelha,
} from '../../lib/marketIndicators';

interface ComparativoCepeaProps {
  /** preço negociado por @ (R$) */
  preco: number | null | undefined;
  /** 'viva' = @ de 30 kg de peso vivo (compra de animal vivo); 'carcaca' = @ de 15 kg de carcaça (abate) */
  base: 'viva' | 'carcaca';
  /** 'comprou' e 'vendeu' só mudam o texto; o cálculo é o mesmo */
  verbo?: 'comprou' | 'vendeu';
  /** a cotação é do boi: outra criação não é comparada com ela */
  especieId?: string | null;
}

/**
 * Linha discreta que compara o preço negociado da @ com a cotação CEPEA do boi gordo, já
 * convertendo @ viva em @ de carcaça pelo rendimento configurado. Some se faltar dado.
 *
 * Uso: <ComparativoCepea preco={Number(formData.preco_arroba)} base="viva" verbo="comprou" />
 */
export const ComparativoCepea: React.FC<ComparativoCepeaProps> = ({
  preco,
  base,
  verbo = 'comprou',
  especieId,
}) => {
  const { data: boi } = useBoiGordoCepea();
  const { rendimentoCarcacaPct } = useParametrosPecuaria();
  const cepea = boi ? Number(boi.value) : 0;
  const c = compararComCepea(Number(preco), base, cepea, rendimentoCarcacaPct);
  if (!c || !boi || !usaMetasDoGado(especieId)) {
    return null;
  }
  const acima = c.diferenca >= 0;
  const cor =
    Math.abs(c.diferencaPct) < 1 ? 'hsl(var(--text-muted))' : acima ? '#d97706' : '#059669';
  // para quem COMPRA, acima da CEPEA é ruim (âmbar); para quem VENDE, é bom
  const corFinal =
    verbo === 'vendeu' && Math.abs(c.diferencaPct) >= 1 ? (acima ? '#059669' : '#d97706') : cor;

  return (
    <div style={{ fontSize: '0.78rem', color: 'hsl(var(--text-muted))', marginTop: 4 }}>
      CEPEA {formatarCotacao(cepea)} ({dataBR(boi.date)}
      {sufixoCotacaoVelha(boi.date).replace(/^ · de \S+ /, ' ')}
      ):{' '}
      <strong style={{ color: corFinal }}>
        {Math.abs(c.diferencaPct) < 0.05
          ? 'em linha'
          : `${verbo} ${Math.abs(c.diferencaPct).toLocaleString('pt-BR', { maximumFractionDigits: 1 })}% ${acima ? 'acima' : 'abaixo'}`}
      </strong>
      {base === 'viva' && (
        <span>
          {' '}
          · {formatarCotacao(c.precoCarcaca)}/@ de carcaça (rend. {rendimentoCarcacaPct}%)
        </span>
      )}
    </div>
  );
};
