import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { Layers, Beef, CheckCircle2, ArrowRight, FileDown } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { formatDateBR } from '../../../utils/date';
import { custoDoApontamento, folhaRateadaNoCusteio } from '../../../utils/custoApontamento';
import { exportToPDF } from '../../../utils/export';
import {
  formatarReais,
  linhasResultadoLote,
  numeroOuNulo,
  rotuloArrobaProduzida,
  type ResultadoLote,
} from '../../../utils/resultadoLote';

interface LoteDetalhesModalProps {
  isOpen: boolean;
  onClose: () => void;
  lote: any | null;
  tenantId?: string | null;
  /** Abre a lista de animais do lote. */
  onVerAnimais: (lote: any) => void;
  /** Quando informado e o lote puder ser finalizado, mostra o botão "Finalizar lote". */
  onFinalizar?: (lote: any) => void;
  /** Resultado do lote (custo da @ produzida, margem) é dado financeiro: só aparece para quem lê o Financeiro. */
  podeVerFinanceiro?: boolean;
}

const fmt = (v: unknown, casas = 1, sufixo = ''): string => {
  const n = Number(v);
  if (v === null || v === undefined || !Number.isFinite(n) || n === 0) {
    return '—';
  }
  return `${n.toFixed(casas).replace('.', ',')}${sufixo}`;
};

// SAN-08: morbidade e mortalidade do lote nos últimos 90 dias (RPC sanidade_indicadores_lote).
const JANELA_SANIDADE_DIAS = 90;
const dataISO = (diasAtras: number): string =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000 - diasAtras * 86400000)
    .toISOString()
    .split('T')[0];
const pct = (n: unknown, qtd: unknown): string =>
  `${Number(n || 0)
    .toFixed(1)
    .replace('.', ',')}% (${Number(qtd || 0)})`;

const cartao: React.CSSProperties = {
  padding: '14px 16px',
  background: 'hsl(var(--bg-main)/0.4)',
  borderRadius: 14,
  border: '1px solid hsl(var(--border))',
};
const rotulo: React.CSSProperties = {
  fontSize: 10,
  fontWeight: 800,
  color: 'hsl(var(--text-muted))',
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  marginBottom: 6,
};
const valor: React.CSSProperties = { fontSize: 18, fontWeight: 800 };
const tituloSecao: React.CSSProperties = {
  fontSize: 12,
  fontWeight: 800,
  textTransform: 'uppercase',
  color: 'hsl(var(--text-muted))',
  margin: '24px 0 10px',
};

export const LoteDetalhesModal: React.FC<LoteDetalhesModalProps> = ({
  isOpen,
  onClose,
  lote,
  tenantId,
  onVerAnimais,
  onFinalizar,
  podeVerFinanceiro,
}) => {
  const loteId: string | undefined = lote?.id;

  // Resultado do lote: o servidor lê o motor único de custo (o mesmo número do Financeiro, da margem do
  // romaneio e do painel). Lote encerrado devolve o retrato gravado no encerramento.
  const { data: resultado, isError: resultadoErro } = useQuery({
    queryKey: ['resultado-lote', tenantId, loteId],
    enabled: isOpen && !!loteId && !!tenantId && !!podeVerFinanceiro,
    staleTime: 60 * 1000,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('resultado_lote', { p_lote_id: loteId as string });
      if (error) {
        throw error;
      }
      return data as unknown as ResultadoLote;
    },
  });

  const { data: movimentos = [], isLoading } = useQuery({
    queryKey: ['lote-movimentos', tenantId, loteId],
    enabled: isOpen && !!loteId && !!tenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('historico_movimentacao_animal')
        .select(
          'id, data_movimentacao, motivo, lote_origem_id, lote_destino_id, animais(brinco), lotes_origem:lote_origem_id(nome), lotes_destino:lote_destino_id(nome)'
        )
        .eq('tenant_id', tenantId as string)
        .or(`lote_origem_id.eq.${loteId},lote_destino_id.eq.${loteId}`)
        .order('data_movimentacao', { ascending: false })
        .limit(30);
      if (error) {
        throw error;
      }
      return (data || []) as any[];
    },
  });

  // Maquinário apontado para o lote (Frota > Apontamento de uso). Esse custo já entra no
  // custo do lote; aqui o usuário vê de onde ele vem. Falha silenciosa: só some a seção.
  const { data: maquinario = [] } = useQuery({
    queryKey: ['lote-maquinario', tenantId, loteId],
    enabled: isOpen && !!loteId && !!tenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('frota_apontamentos')
        .select(
          'id, data, uso, atividade, custo_total, custo_operador, maquinas:maquina_id(nome, tipo_medidor)'
        )
        .eq('tenant_id', tenantId as string)
        .eq('lote_id', loteId as string)
        .order('data', { ascending: false })
        .limit(50);
      if (error) {
        return [] as any[];
      }
      const folhaRateada = await folhaRateadaNoCusteio(tenantId as string);
      return ((data || []) as any[]).map((a) => ({
        ...a,
        custo: custoDoApontamento(a, folhaRateada),
      }));
    },
  });

  // Falha silenciosa (perfil sem acesso à sanidade): só some a seção.
  const { data: saude } = useQuery({
    queryKey: ['lote-saude', tenantId, loteId],
    enabled: isOpen && !!loteId && !!tenantId,
    queryFn: async () => {
      const { data, error } = await (supabase as any).rpc('sanidade_indicadores_lote', {
        p_lote_id: loteId,
        p_inicio: dataISO(JANELA_SANIDADE_DIAS),
        p_fim: dataISO(0),
      });
      if (error) {
        return null;
      }
      const linha = Array.isArray(data) ? data[0] : data;
      return (linha ?? null) as {
        casos: number;
        animais_com_caso: number;
        morbidade_pct: number;
        mortes: number;
        mortalidade_pct: number;
        casos_retratados: number;
        retratamento_pct: number;
        custo_por_caso: number;
      } | null;
    },
  });

  // SAN-16: custo sanitário do lote nos últimos 90 dias (RPC sanidade_painel, custo_por_lote).
  const { data: custoSanidade } = useQuery({
    queryKey: ['lote-custo-sanidade', tenantId, loteId],
    enabled: isOpen && !!loteId && !!tenantId,
    queryFn: async () => {
      const { data, error } = await (supabase as any).rpc('sanidade_painel', {
        p_fazenda_id: lote?.fazenda_id ?? null,
        p_inicio: dataISO(JANELA_SANIDADE_DIAS),
        p_fim: dataISO(0),
      });
      if (error) {
        return null;
      }
      const lista = ((data as any)?.custo_por_lote ?? []) as Array<{
        lote_id: string;
        cabecas: number;
        custo: number;
        custo_por_cabeca: number;
      }>;
      return (
        lista.find((l) => l.lote_id === loteId) ?? {
          lote_id: loteId,
          cabecas: 0,
          custo: 0,
          custo_por_cabeca: 0,
        }
      );
    },
  });

  if (!lote) {
    return null;
  }

  const custoMaquinario = maquinario.reduce((s, a) => s + (Number(a.custo) || 0), 0);
  const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

  const status = String(lote.status || 'ATIVO').toUpperCase();
  const qtd = Number(lote.quantidade_animais) || 0;
  const cap = Number(lote.capacidade) || 0;
  const alertas: Array<{ nivel: string; texto: string }> = lote.alertas || [];
  const podeFinalizar = !!onFinalizar && status === 'ATIVO' && qtd === 0;

  const footer = (
    <div style={{ display: 'flex', gap: 12, justifyContent: 'flex-end', width: '100%' }}>
      <button type="button" className="glass-btn secondary" onClick={() => onVerAnimais(lote)}>
        <Beef size={16} /> Ver animais
      </button>
      {podeVerFinanceiro && resultado && (
        <button
          type="button"
          className="glass-btn secondary"
          onClick={() =>
            exportToPDF(
              linhasResultadoLote(resultado),
              `resultado-lote-${String(resultado.lote_nome || lote.nome || 'lote').replace(/\s+/g, '-')}`,
              `Resultado do lote ${resultado.lote_nome || lote.nome || ''}`.trim()
            )
          }
        >
          <FileDown size={16} /> Exportar PDF
        </button>
      )}
      {podeFinalizar && (
        <button type="button" className="glass-btn secondary" onClick={() => onFinalizar?.(lote)}>
          <CheckCircle2 size={16} /> Encerrar lote
        </button>
      )}
      <button type="button" className="primary-btn" onClick={onClose}>
        Fechar
      </button>
    </div>
  );

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title={lote.nome || 'Lote'}
      subtitle={`${status.charAt(0)}${status.slice(1).toLowerCase()} · ${lote.finalidade || 'Finalidade não definida'}`}
      icon={Layers}
      size="large"
      hideSubmit={true}
      customFooter={footer}
    >
      <div style={{ gridColumn: 'span 4' }}>
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 12 }}>
          <div style={cartao}>
            <div style={rotulo}>Ocupação</div>
            <div style={valor}>
              {qtd}
              {cap > 0 ? ` / ${cap}` : ''} cab.
            </div>
          </div>
          <div style={cartao}>
            <div style={rotulo}>Peso médio</div>
            <div style={valor}>{fmt(lote.peso_medio, 1, ' kg')}</div>
          </div>
          <div style={cartao}>
            <div style={rotulo}>GMD real / meta</div>
            <div style={valor}>
              {fmt(lote.gmd_real, 3)} / {fmt(lote.gmd_alvo, 2)}
            </div>
          </div>
          <div style={cartao}>
            <div style={rotulo}>Uniformidade (CV)</div>
            <div style={valor}>{fmt(lote.cv_peso, 1, '%')}</div>
          </div>
          <div style={cartao}>
            <div style={rotulo}>Início</div>
            <div style={valor}>{formatDateBR(lote.data_inicio)}</div>
          </div>
          <div style={cartao}>
            <div style={rotulo}>Fim previsto</div>
            <div style={valor}>{formatDateBR(lote.data_fim_prevista)}</div>
          </div>
          <div style={cartao}>
            <div style={rotulo}>Peso-alvo</div>
            <div style={valor}>{fmt(lote.peso_alvo, 0, ' kg')}</div>
          </div>
          <div style={cartao}>
            <div style={rotulo}>Projeção do peso-alvo</div>
            <div style={valor}>{formatDateBR(lote.projecao_peso_alvo)}</div>
          </div>
        </div>

        {podeVerFinanceiro && (
          <>
            <div style={tituloSecao}>
              Resultado do lote
              {resultado?.fechado
                ? ` · encerrado${resultado.fechado_em ? ` em ${formatDateBR(String(resultado.fechado_em).slice(0, 10))}` : ''} (valores guardados)`
                : ' · parcial, até o lote ser encerrado'}
            </div>
            {resultadoErro ? (
              <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
                Não foi possível calcular o resultado agora.
              </div>
            ) : !resultado ? (
              <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>Calculando…</div>
            ) : (
              <>
                <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 12 }}>
                  <div
                    style={cartao}
                    title="Custo de produção (trato, sanidade e demais custos, sem a compra do animal) dividido pelas @ de carcaça ganhas. @ = 15 kg."
                  >
                    <div style={rotulo}>
                      {rotuloArrobaProduzida(resultado.principal_sem_perdas)}
                    </div>
                    <div style={valor}>{formatarReais(resultado.custo_arroba_produzida)}</div>
                    <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 4 }}>
                      com perdas {formatarReais(resultado.custo_arroba_produzida_com_perdas)} · sem{' '}
                      {formatarReais(resultado.custo_arroba_produzida_sem_perdas)}
                    </div>
                  </div>
                  <div style={cartao}>
                    <div style={rotulo}>Custo por cabeça-dia</div>
                    <div style={valor}>{formatarReais(resultado.custo_cabeca_dia)}</div>
                    <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 4 }}>
                      {numeroOuNulo(resultado.cabeca_dias) !== null
                        ? `${Math.round(Number(resultado.cabeca_dias))} cabeça-dias`
                        : 'sem base'}
                    </div>
                  </div>
                  <div style={cartao}>
                    <div style={rotulo}>Margem do lote</div>
                    <div
                      style={{
                        ...valor,
                        color: Number(resultado.margem) < 0 ? '#e11d48' : '#059669',
                      }}
                    >
                      {formatarReais(resultado.margem)}
                    </div>
                    <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 4 }}>
                      {formatarReais(resultado.margem_cabeca)} por cabeça ·{' '}
                      {formatarReais(resultado.margem_arroba)} por @
                    </div>
                  </div>
                  <div style={cartao}>
                    <div style={rotulo}>Receita</div>
                    <div style={valor}>{formatarReais(resultado.receita)}</div>
                    {resultado.receita_estimada && (
                      <div style={{ fontSize: 11, color: '#d97706', marginTop: 4 }}>
                        inclui venda sem acerto (valor estimado)
                      </div>
                    )}
                  </div>
                  <div style={cartao}>
                    <div style={rotulo}>Custo dos animais</div>
                    <div style={valor}>{formatarReais(resultado.custo_total_com_perdas)}</div>
                    <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 4 }}>
                      compra {formatarReais(resultado.custo_aquisicao)} · trato{' '}
                      {formatarReais(resultado.custo_nutricao)} · sanidade{' '}
                      {formatarReais(resultado.custo_sanidade)}
                      {Number(resultado.custo_despesas) > 0 &&
                        ` · despesas ${formatarReais(resultado.custo_despesas)}`}
                    </div>
                    {Number(resultado.despesas_sem_animais) > 0 && (
                      <div style={{ fontSize: 11, color: '#d97706', marginTop: 4 }}>
                        {formatarReais(resultado.despesas_sem_animais)} em despesas de mês sem
                        animais no lote: confira a data de emissão
                      </div>
                    )}
                  </div>
                  <div style={cartao}>
                    <div style={rotulo}>Cabeças</div>
                    <div style={valor}>{resultado.cabecas_entraram ?? 0} entraram</div>
                    <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 4 }}>
                      {resultado.vendidas ?? 0} vendidas · {resultado.perdas_qtd ?? 0} perdas ·{' '}
                      {resultado.cabecas_atuais ?? 0} no lote
                      {Number(resultado.cabecas_soltas) > 0 &&
                        ` · ${resultado.cabecas_soltas} soltas vivas`}
                    </div>
                  </div>
                  {(Number(resultado.custo_fixo_lote) > 0 ||
                    Number(resultado.custo_operacional_confinamento) > 0) && (
                    <div style={cartao}>
                      <div style={rotulo}>Custos do lote (fora dos animais)</div>
                      <div style={valor}>
                        {formatarReais(
                          Number(resultado.custo_fixo_lote ?? 0) +
                            Number(resultado.custo_operacional_confinamento ?? 0)
                        )}
                      </div>
                      <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 4 }}>
                        fixo {formatarReais(resultado.custo_fixo_lote)} · operacional do
                        confinamento {formatarReais(resultado.custo_operacional_confinamento)}
                      </div>
                    </div>
                  )}
                  <div style={cartao}>
                    <div style={rotulo}>Perdas por morte</div>
                    <div style={valor}>{formatarReais(resultado.custo_perdas)}</div>
                  </div>
                  <div style={cartao}>
                    <div style={rotulo}>@ produzidas</div>
                    <div style={valor}>{fmt(resultado.arrobas_produzidas, 1, ' @')}</div>
                  </div>
                </div>
              </>
            )}
          </>
        )}

        <div style={tituloSecao}>Pontos de atenção</div>
        {alertas.length === 0 ? (
          <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
            Nenhum ponto de atenção para este lote.
          </div>
        ) : (
          <div className="card-alerts" style={{ flexDirection: 'column', alignItems: 'stretch' }}>
            {alertas.map((a, i) => (
              <span key={i} className={`lot-alert ${a.nivel}`} style={{ maxWidth: 'none' }}>
                {a.texto}
              </span>
            ))}
          </div>
        )}

        {saude && (
          <>
            <div style={tituloSecao}>
              Saúde do lote · últimos {JANELA_SANIDADE_DIAS} dias
              {saude.casos === 0 && saude.mortes === 0 ? ' · sem casos clínicos nem mortes' : ''}
            </div>
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 12 }}>
              <div style={cartao}>
                <div style={rotulo}>Morbidade</div>
                <div style={valor}>{pct(saude.morbidade_pct, saude.animais_com_caso)}</div>
              </div>
              <div style={cartao}>
                <div style={rotulo}>Mortalidade</div>
                <div style={valor}>{pct(saude.mortalidade_pct, saude.mortes)}</div>
              </div>
              <div style={cartao}>
                <div style={rotulo}>Retratamento</div>
                <div style={valor}>{pct(saude.retratamento_pct, saude.casos_retratados)}</div>
              </div>
              {custoSanidade && (
                <div style={cartao}>
                  <div style={rotulo}>Custo sanitário ({JANELA_SANIDADE_DIAS}d)</div>
                  <div style={valor}>{brl(Number(custoSanidade.custo) || 0)}</div>
                  <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                    {brl(Number(custoSanidade.custo_por_cabeca) || 0)}/cab ·{' '}
                    {Number(custoSanidade.cabecas) || 0} animais
                  </div>
                </div>
              )}
              <div style={cartao}>
                <div style={rotulo}>Custo por caso</div>
                <div style={valor}>{brl(Number(saude.custo_por_caso) || 0)}</div>
              </div>
            </div>
          </>
        )}

        {maquinario.length > 0 && (
          <>
            <div style={tituloSecao}>
              Maquinário apontado · {brl(custoMaquinario)} (dividido entre os animais presentes no
              lote em cada data)
            </div>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
              {maquinario.map((a) => (
                <div
                  key={a.id}
                  style={{
                    ...cartao,
                    padding: '10px 14px',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 12,
                    fontSize: 13,
                  }}
                >
                  <span style={{ minWidth: 84, color: 'hsl(var(--text-muted))' }}>
                    {formatDateBR(a.data)}
                  </span>
                  <span style={{ fontWeight: 700 }}>{a.maquinas?.nome || 'Máquina'}</span>
                  <span style={{ color: 'hsl(var(--text-muted))' }}>
                    {a.atividade} ·{' '}
                    {fmt(a.uso, 1, a.maquinas?.tipo_medidor === 'Odômetro' ? ' km' : ' h')}
                  </span>
                  <span style={{ marginLeft: 'auto', fontWeight: 700 }}>
                    {a.custo ? brl(Number(a.custo)) : 'sem custo'}
                  </span>
                </div>
              ))}
            </div>
          </>
        )}

        <div style={tituloSecao}>Últimas movimentações</div>
        {isLoading ? (
          <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>Carregando…</div>
        ) : movimentos.length === 0 ? (
          <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
            Nenhuma movimentação registrada para este lote.
          </div>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
            {movimentos.map((m) => {
              const entrada = m.lote_destino_id === loteId;
              const brinco = m.animais?.brinco || '—';
              const outro = entrada
                ? m.lotes_origem?.nome || 'Sem lote'
                : m.lotes_destino?.nome || 'Sem lote';
              return (
                <div
                  key={m.id}
                  style={{
                    ...cartao,
                    padding: '10px 14px',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 12,
                    fontSize: 13,
                  }}
                >
                  <span style={{ minWidth: 84, color: 'hsl(var(--text-muted))' }}>
                    {formatDateBR(m.data_movimentacao)}
                  </span>
                  <span
                    style={{
                      fontWeight: 800,
                      minWidth: 64,
                      color: entrada ? '#16a34a' : '#d97706',
                    }}
                  >
                    {entrada ? 'Entrada' : 'Saída'}
                  </span>
                  <span style={{ fontWeight: 700 }}>{brinco}</span>
                  <span
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: 6,
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    {entrada ? 'de' : 'para'} <ArrowRight size={12} /> {outro}
                  </span>
                  {m.motivo && (
                    <span style={{ marginLeft: 'auto', color: 'hsl(var(--text-muted))' }}>
                      {m.motivo}
                    </span>
                  )}
                </div>
              );
            })}
          </div>
        )}
      </div>
    </SidePanel>
  );
};
