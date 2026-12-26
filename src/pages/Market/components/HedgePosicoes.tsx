/**
 * Posições de hedge na B3 (MER-04). Posição de derivativo: NÃO é contrato de venda física e não aparece
 * na carteira de Vendas. Ajuste e encerramento passam pelas funções do banco.
 */
import { AjustesHedgeNoFinanceiro } from '../../../components/AjustesHedgeNoFinanceiro';
import { concordar } from '../../../lib/concordar';
import React, { useCallback, useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { getTodayStr, formatDateBR } from '../../../utils/date';
import { ARROBAS_POR_CONTRATO_BGI } from '../../../lib/hedge';
import { numeroBr } from '../../../utils/numeroDigitado';

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

export interface RascunhoPosicao {
  ticker: string;
  vencimento: string;
  contratos: number;
  precoEntrada: number;
  custoOperacao: number;
  margemDepositada: number;
}

interface Posicao {
  id: string;
  ticker: string;
  vencimento: string;
  lado: string;
  contratos: number;
  arrobas_total: number;
  preco_entrada: number;
  data_entrada: string;
  corretora: string | null;
  margem_depositada: number;
  custo_operacao: number;
  status: string;
  preco_saida: number | null;
  data_saida: string | null;
  ajuste_total: number;
  ajustes_qtd: number;
  ajuste_ultimo_preco: number | null;
  resultado_liquido: number;
  lote_id: string | null;
}

export const HedgePosicoes: React.FC<{
  rascunho: RascunhoPosicao | null;
  onRegistrada: () => void;
}> = ({ rascunho, onRegistrada }) => {
  const { activeTenantId, activeFarmId, canCreate } = useFarmFilter();
  const { can } = usePermissions();
  const podeEscrever = can('mercado', 'write') || can('comercial_pedidos', 'write');
  const [posicoes, setPosicoes] = useState<Posicao[]>([]);
  const [lotes, setLotes] = useState<{ id: string; nome: string }[]>([]);
  const [corretora, setCorretora] = useState('');
  const [dataEntrada, setDataEntrada] = useState(getTodayStr());
  const [lote, setLote] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [precoAjuste, setPrecoAjuste] = useState<Record<string, string>>({});
  const [dataAjuste, setDataAjuste] = useState<Record<string, string>>({});

  const carregar = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    const { data } = await supabase
      .from('vw_hedge_posicoes')
      .select('*')
      .eq('tenant_id', activeTenantId)
      .order('status', { ascending: true })
      .order('vencimento', { ascending: true });
    setPosicoes((data || []) as unknown as Posicao[]);
    const l = await supabase
      .from('lotes')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .order('nome')
      .limit(200);
    setLotes((l.data || []) as { id: string; nome: string }[]);
  }, [activeTenantId]);

  useEffect(() => {
    queueMicrotask(() => {
      void carregar();
    });
  }, [carregar]);

  const registrar = async () => {
    if (!rascunho) {
      return;
    }
    if (!podeEscrever) {
      toast.error('Seu perfil não pode registrar posição de hedge.');
      return;
    }
    if (!canCreate || !activeFarmId) {
      toast.error('Selecione uma fazenda para registrar a posição.');
      return;
    }
    setSalvando(true);
    const { error } = await supabase.from('hedge_posicoes').insert({
      tenant_id: activeTenantId,
      fazenda_id: activeFarmId,
      ativo: 'BGI',
      ticker: rascunho.ticker,
      vencimento: rascunho.vencimento,
      lado: 'VENDIDO',
      contratos: rascunho.contratos,
      arrobas_por_contrato: ARROBAS_POR_CONTRATO_BGI,
      preco_entrada: rascunho.precoEntrada,
      data_entrada: dataEntrada,
      corretora: corretora.trim() || null,
      margem_depositada: rascunho.margemDepositada,
      custo_operacao: rascunho.custoOperacao,
      lote_id: lote || null,
    });
    setSalvando(false);
    if (error) {
      toast.error(`❌ ${error.message}`);
      return;
    }
    toast.success('Posição registrada. Ela não cria contrato de venda.');
    setCorretora('');
    setLote('');
    onRegistrada();
    void carregar();
  };

  const chamar = async (fn: string, args: Record<string, unknown>, ok: string) => {
    const { error } = await supabase.rpc(fn, args);
    if (error) {
      toast.error(`❌ ${error.message}`);
      return;
    }
    toast.success(ok);
    void carregar();
  };

  const campo: React.CSSProperties = { height: 36, padding: '0 8px' };

  return (
    <section className="intelligence-panel premium-card" style={{ marginBottom: 24 }}>
      <div className="panel-header-tauze">
        <div className="title-info">
          <div>
            <h3>Posições na B3</h3>
            <p>
              Controle interno da posição de derivativo: vencimento, margem e ajuste do dia. Não
              envia ordem à corretora e não vira contrato de venda.
            </p>
          </div>
        </div>
      </div>

      {rascunho && podeEscrever && (
        <div
          style={{
            display: 'flex',
            gap: 12,
            flexWrap: 'wrap',
            alignItems: 'flex-end',
            margin: '12px 0 20px',
            padding: 12,
            border: '1px dashed hsl(var(--border))',
            borderRadius: 12,
          }}
        >
          <div style={{ fontSize: 13, fontWeight: 700, flexBasis: '100%' }}>
            {concordar(
              `Registrar posição vendida: ${rascunho.ticker} · ${rascunho.contratos} contrato(s) a R$ ${rascunho.precoEntrada.toLocaleString('pt-BR', { minimumFractionDigits: 2 })} · vence em ${formatDateBR(rascunho.vencimento)}`
            )}
          </div>
          <label style={{ fontSize: 12 }}>
            Data da entrada
            <br />
            <input
              className="market-select-tauze"
              style={campo}
              type="date"
              value={dataEntrada}
              onChange={(e) => setDataEntrada(e.target.value)}
            />
          </label>
          <label style={{ fontSize: 12 }}>
            Corretora
            <br />
            <input
              className="market-select-tauze"
              style={campo}
              value={corretora}
              onChange={(e) => setCorretora(e.target.value)}
            />
          </label>
          <label style={{ fontSize: 12 }}>
            Lote protegido (opcional)
            <br />
            <select
              className="market-select-tauze"
              style={campo}
              value={lote}
              onChange={(e) => setLote(e.target.value)}
            >
              <option value="">Nenhum</option>
              {lotes.map((l) => (
                <option key={l.id} value={l.id}>
                  {l.nome}
                </option>
              ))}
            </select>
          </label>
          <button
            type="button"
            className="glass-btn primary"
            style={{ height: 36 }}
            disabled={salvando}
            onClick={registrar}
          >
            Registrar posição na B3
          </button>
        </div>
      )}

      {posicoes.length === 0 ? (
        <p style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>Nenhuma posição registrada.</p>
      ) : (
        <div style={{ overflowX: 'auto' }}>
          <table className="tabela-quadro">
            <thead>
              <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                <th>Contrato</th>
                <th>Lado</th>
                <th>Contratos (@)</th>
                <th>Entrada</th>
                <th>Vencimento</th>
                <th>Margem</th>
                <th>Ajustes</th>
                <th>Resultado líquido</th>
                <th>Situação</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {posicoes.map((p) => (
                <tr key={p.id} style={{ borderTop: '1px solid hsl(var(--border))' }}>
                  <td style={{ fontWeight: 700 }}>
                    {p.ticker}
                    {p.corretora ? (
                      <small style={{ display: 'block', fontWeight: 400 }}>{p.corretora}</small>
                    ) : null}
                  </td>
                  <td>{p.lado === 'VENDIDO' ? 'Vendido' : 'Comprado'}</td>
                  <td>
                    {p.contratos} ({Number(p.arrobas_total).toLocaleString('pt-BR')} @)
                  </td>
                  <td>
                    R${' '}
                    {Number(p.preco_entrada).toLocaleString('pt-BR', { minimumFractionDigits: 2 })}
                    <small style={{ display: 'block' }}>{formatDateBR(p.data_entrada)}</small>
                  </td>
                  <td>{formatDateBR(p.vencimento)}</td>
                  <td>{brl(Number(p.margem_depositada))}</td>
                  <td style={{ color: Number(p.ajuste_total) < 0 ? '#ef4444' : undefined }}>
                    {brl(Number(p.ajuste_total))}
                    <small style={{ display: 'block' }}>
                      {concordar(`${p.ajustes_qtd} lançamento(s)`)}
                    </small>
                  </td>
                  <td style={{ fontWeight: 700 }}>{brl(Number(p.resultado_liquido))}</td>
                  <td>
                    {p.status === 'ABERTA'
                      ? 'Aberta'
                      : `Encerrada a R$ ${Number(p.preco_saida).toLocaleString('pt-BR', { minimumFractionDigits: 2 })} em ${formatDateBR(p.data_saida || '')}`}
                  </td>
                  <td>
                    {/* Vale também depois de encerrada: o ajuste do encerramento é dinheiro na corretora. */}
                    {podeEscrever && (
                      <AjustesHedgeNoFinanceiro
                        origem="POSICAO"
                        paiId={p.id}
                        versao={`${p.status}-${p.ajustes_qtd}-${p.ajuste_total}`}
                      />
                    )}
                    {p.status === 'ABERTA' && podeEscrever && (
                      <div
                        style={{ display: 'flex', gap: 4, flexWrap: 'wrap', alignItems: 'center' }}
                      >
                        <input
                          className="market-select-tauze"
                          style={{ ...campo, width: 130 }}
                          type="date"
                          value={dataAjuste[p.id] ?? getTodayStr()}
                          onChange={(e) => setDataAjuste({ ...dataAjuste, [p.id]: e.target.value })}
                        />
                        <input
                          className="market-select-tauze"
                          style={{ ...campo, width: 90 }}
                          inputMode="decimal"
                          placeholder="R$/@"
                          aria-label={`Preço de ajuste de ${p.ticker}`}
                          value={precoAjuste[p.id] ?? ''}
                          onChange={(e) =>
                            setPrecoAjuste({ ...precoAjuste, [p.id]: e.target.value })
                          }
                        />
                        <button
                          type="button"
                          className="glass-btn secondary"
                          onClick={() => {
                            const preco = numeroBr(precoAjuste[p.id]);
                            if (!(preco > 0)) {
                              toast.error('Informe o preço de ajuste (R$/@).');
                              return;
                            }
                            void chamar(
                              'hedge_lancar_ajuste',
                              {
                                p_posicao_id: p.id,
                                p_data: dataAjuste[p.id] ?? getTodayStr(),
                                p_preco_ajuste: preco,
                              },
                              'Ajuste lançado.'
                            );
                            setPrecoAjuste({ ...precoAjuste, [p.id]: '' });
                          }}
                        >
                          Lançar ajuste
                        </button>
                        {p.ajustes_qtd > 0 && (
                          <button
                            type="button"
                            className="glass-btn secondary"
                            onClick={() =>
                              void chamar(
                                'hedge_desfazer_ultimo_ajuste',
                                { p_posicao_id: p.id },
                                'Último ajuste desfeito.'
                              )
                            }
                          >
                            Desfazer último
                          </button>
                        )}
                        <button
                          type="button"
                          className="glass-btn secondary"
                          onClick={() => {
                            const preco = numeroBr(precoAjuste[p.id]);
                            if (!(preco > 0)) {
                              toast.error('Informe o preço de saída no campo R$/@ para encerrar.');
                              return;
                            }
                            void chamar(
                              'hedge_encerrar_posicao',
                              {
                                p_posicao_id: p.id,
                                p_data: dataAjuste[p.id] ?? getTodayStr(),
                                p_preco_saida: preco,
                              },
                              'Posição encerrada.'
                            );
                          }}
                        >
                          Encerrar a esse preço
                        </button>
                      </div>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
};
