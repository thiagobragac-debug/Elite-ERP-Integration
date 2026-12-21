import React, { useEffect, useMemo, useState } from 'react';
import { Repeat } from 'lucide-react';
import { fetchHistoricalQuotes } from '../../../lib/marketQueries';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import {
  dataBR,
  formatarCotacao,
  indicadorPorId,
  agioBezerro,
  lerNumeroBR,
  precoMedioDiesel,
  resumoRelacao,
  serieRelacao,
} from '../../../lib/marketIndicators';
import './RelacaoTrocaPanel.css';
import { hojeMaisDiasBrasilia } from '../../../utils/date';

interface Cotacao {
  date: string;
  value: number;
}

const PESO_BOI_PADRAO_ARROBAS = 18;
const num = (n: number, casas = 2) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });

const leituraDoDesvio = (pct: number): string => {
  if (Math.abs(pct) < 3) {
    return 'em linha com a média';
  }
  return pct > 0
    ? `${num(Math.abs(pct), 1)}% acima da média: bezerro caro frente ao boi gordo`
    : `${num(Math.abs(pct), 1)}% abaixo da média: bezerro barato frente ao boi gordo`;
};

/**
 * Relação de troca do ciclo de cria/recria: quantas arrobas de boi gordo pagam um bezerro
 * (preço do bezerro ÷ preço da @) e quantos bezerros um boi gordo compra. Compara com a
 * média dos últimos 12 meses, em datas em que as duas cotações existem.
 */
export const RelacaoTrocaPanel: React.FC = () => {
  const [boi, setBoi] = useState<Cotacao[]>([]);
  const [ms, setMs] = useState<Cotacao[]>([]);
  const [sp, setSp] = useState<Cotacao[]>([]);
  const [milho, setMilho] = useState<Cotacao[]>([]);
  const [pesoBezerroTxt, setPesoBezerroTxt] = useState('200');
  const [pesoTxt, setPesoTxt] = useState(String(PESO_BOI_PADRAO_ARROBAS));
  const [erro, setErro] = useState(false);
  const { activeTenantId } = useTenant();
  const [diesel, setDiesel] = useState<number | null>(null);

  // diesel do cliente: preço médio pago nos abastecimentos dos últimos 30 dias
  useEffect(() => {
    if (!activeTenantId) {
      return;
    }
    let vivo = true;
    const desde = hojeMaisDiasBrasilia(-30);
    supabase
      .from('abastecimentos')
      .select('litros, valor_total, tipo_combustivel, valor_combustivel, litros_combustivel')
      .eq('tenant_id', activeTenantId)
      .gte('data', desde)
      .limit(1000)
      .then(({ data }) => {
        if (vivo) {
          setDiesel(precoMedioDiesel(data ?? []));
        }
      });
    return () => {
      vivo = false;
    };
  }, [activeTenantId]);

  useEffect(() => {
    let vivo = true;
    const d = new Date();
    d.setFullYear(d.getFullYear() - 1);
    const ini = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    Promise.all([
      fetchHistoricalQuotes('boi_gordo_cepea', ini, undefined, true),
      fetchHistoricalQuotes('bezerro_ms_cepea', ini, undefined, true),
      fetchHistoricalQuotes('bezerro_sp_cepea', ini, undefined, true),
      // milho é opcional: sem a cotação, só some a linha de sacas por arroba
      fetchHistoricalQuotes('milho_cepea', ini, undefined, true).catch(() => [] as Cotacao[]),
    ])
      .then(([b, m, s, mi]) => {
        if (vivo) {
          setBoi(b);
          setMs(m);
          setSp(s);
          setMilho(mi);
        }
      })
      .catch((e) => {
        console.error('Falha ao carregar relação de troca:', e);
        if (vivo) {
          setErro(true);
        }
      });
    return () => {
      vivo = false;
    };
  }, []);

  const peso = lerNumeroBR(pesoTxt);
  const pesoBezerro = lerNumeroBR(pesoBezerroTxt);
  const pesoOk = Number.isFinite(peso) && peso > 0 && peso < 60;

  const linhas = useMemo(
    () =>
      [
        { nome: 'Bezerro MS', resumo: resumoRelacao(serieRelacao(ms, boi)), preco: ms },
        { nome: 'Bezerro SP', resumo: resumoRelacao(serieRelacao(sp, boi)), preco: sp },
      ].filter((l) => l.resumo !== null),
    [boi, ms, sp]
  );

  if (erro || linhas.length === 0) {
    return (
      <section className="intelligence-panel premium-card rtp" role="status">
        <p style={{ margin: 0 }}>
          {erro
            ? 'Relação de troca: não foi possível carregar agora. Tente de novo em instantes.'
            : 'Relação de troca: ainda não há cotações de boi e bezerro suficientes para calcular.'}
        </p>
      </section>
    );
  }

  const precoArroba = boi.length ? boi[boi.length - 1].value : null;
  const precoMilho = milho.length ? milho[milho.length - 1].value : null;
  const sacasPorArroba =
    precoArroba && precoMilho && precoMilho > 0 ? precoArroba / precoMilho : null;

  return (
    <section className="intelligence-panel premium-card rtp">
      <div className="rtp-head">
        <div className="title-info">
          <Repeat size={20} className="text-brand" />
          <div>
            <h3>Relação de troca</h3>
            <p>Quantas arrobas de boi gordo pagam um bezerro, comparado aos últimos 12 meses</p>
          </div>
        </div>
        <label className="rtp-peso">
          Boi gordo de
          <input
            inputMode="decimal"
            value={pesoTxt}
            onChange={(e) => setPesoTxt(e.target.value)}
            aria-label="Arrobas do boi gordo"
          />
          @
        </label>
        <label className="rtp-peso">
          Bezerro de
          <input
            inputMode="decimal"
            value={pesoBezerroTxt}
            onChange={(e) => setPesoBezerroTxt(e.target.value)}
            aria-label="Peso do bezerro em kg"
          />
          kg
        </label>
      </div>

      {sacasPorArroba !== null && (
        <p className="rtp-linha" data-testid="rtp-milho">
          1 @ de boi gordo compra <strong>{num(sacasPorArroba)}</strong> sacas de milho (confinar
          fica mais atraente quanto maior este número).
        </p>
      )}

      {diesel !== null && precoArroba !== null && (
        <p className="rtp-linha" data-testid="rtp-diesel">
          1 @ de boi gordo compra <strong>{num(precoArroba / diesel, 0)} L</strong> de diesel, a{' '}
          {formatarCotacao(diesel)} o litro · origem:{' '}
          {indicadorPorId('diesel_cliente')?.fonte ?? 'seus abastecimentos dos últimos 30 dias'}.
        </p>
      )}

      <div className="rtp-grid">
        {linhas.map(({ nome, resumo, preco }) => {
          const r = resumo!;
          const ultimoPreco = preco[preco.length - 1]?.value ?? null;
          const agio = agioBezerro(ultimoPreco, pesoBezerro, precoArroba);
          const bezerrosPorBoi =
            pesoOk && ultimoPreco && precoArroba ? (peso * precoArroba) / ultimoPreco : null;
          return (
            <div className="rtp-card" key={nome}>
              <div className="rtp-nome">{nome}</div>
              <div className="rtp-valor">
                {num(r.atual)} <span>@ por bezerro</span>
              </div>
              {bezerrosPorBoi !== null && (
                <div className="rtp-linha">
                  1 boi de {num(peso, peso % 1 ? 1 : 0)} @ compra{' '}
                  <strong>{num(bezerrosPorBoi)}</strong> bezerros
                </div>
              )}
              {agio && (
                <div className="rtp-linha" data-testid="rtp-agio">
                  {formatarCotacao(agio.precoKg)}/kg · ágio de{' '}
                  <strong>{num(agio.agioPct, 1)}%</strong> sobre o boi gordo vivo
                </div>
              )}
              <div className="rtp-barra" title={`Mín. ${num(r.minimo)} · máx. ${num(r.maximo)}`}>
                <span style={{ left: `${Math.min(100, Math.max(0, r.posicaoPct))}%` }} />
              </div>
              <div className="rtp-escala">
                <span>{num(r.minimo)}</span>
                <span>média {num(r.media)}</span>
                <span>{num(r.maximo)}</span>
              </div>
              <div className="rtp-leitura">{leituraDoDesvio(r.desvioMediaPct)}</div>
              <div className="rtp-fonte">
                {formatarCotacao(ultimoPreco)} ÷ {formatarCotacao(precoArroba)} · {dataBR(r.data)} ·
                média de {r.pontos} {r.pontos === 1 ? 'dia' : 'dias'} com cotação nos últimos 12
                meses
              </div>
            </div>
          );
        })}
      </div>
    </section>
  );
};
