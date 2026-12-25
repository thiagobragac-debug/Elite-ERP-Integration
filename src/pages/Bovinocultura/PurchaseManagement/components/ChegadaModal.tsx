import { useCriacao } from '../../../../hooks/useCriacao';
import { pesagemMinKg } from '../../../../constants/especies';
import { concordar } from '../../../../lib/concordar';
import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import {
  CheckCircle,
  Calendar,
  Scale,
  AlertTriangle,
  FileText,
  FlaskConical,
  MapPin,
  Skull,
} from 'lucide-react';
import { SidePanel } from '../../../../components/Layout/SidePanel';
import { supabase } from '../../../../lib/supabase';
import {
  calcularQuebraTransporte,
  pesoTotalDeChegada,
  quarentenaAte,
  todayISO,
  valorFinalNaChegada,
  quebraPedeConfirmacao,
  QUEBRA_ESPERADA,
  BASE_PESO_LABEL,
  type BasePeso,
  pesoNaFaixa,
} from '../utils/purchaseRules';
import { CampoNumero } from '../../../../components/Form/CampoNumero';

export interface DadosChegadaCompra {
  dataChegada: string;
  /** Peso total dos animais que chegaram vivos (null = não pesou). */
  pesoChegadaKg: number | null;
  /** Pasto que recebe os animais (null = decide depois, em Pastos). */
  pastoId: string | null;
  /** Animais que morreram no transporte: recebem baixa por morte na data da chegada. */
  mortos: string[];
  /** Valor final recalculado pela base de peso combinada (null = o valor da compra não muda). */
  valorFinal: number | null;
  /** Peso fora da faixa (VIVO-02) confirmado pelo usuário. */
  pesoConfirmado: boolean;
  /** CPG-02: GTA digitada na chegada, quando a compra ainda não tinha. */
  gtaNumero: string | null;
  /** Por que os animais chegaram sem GTA. */
  semGtaMotivo: string | null;
}

interface ChegadaModalProps {
  isOpen: boolean;
  compra: any | null;
  loading?: boolean;
  onClose: () => void;
  onConfirm: (dados: DadosChegadaCompra) => void;
}

const fmtBR = (iso: string) => new Date(`${iso}T00:00:00`).toLocaleDateString('pt-BR');

/** Quebra acima deste valor (%) merece um alerta: costuma ser erro de digitação ou transporte ruim. */
const QUEBRA_ALERTA_PCT = 8;

export const ChegadaModal: React.FC<ChegadaModalProps> = ({
  isOpen,
  compra,
  loading,
  onClose,
  onConfirm,
}) => {
  const [dataChegada, setDataChegada] = useState('');
  const { especieId } = useCriacao();
  const [modo, setModo] = useState<'total' | 'medio'>('total');
  const [peso, setPeso] = useState('');
  const [pastoId, setPastoId] = useState('');
  const [mortos, setMortos] = useState<Set<string>>(new Set());
  const [confirmaPeso, setConfirmaPeso] = useState(false);
  const [gta, setGta] = useState('');
  const [semGta, setSemGta] = useState(false);
  const [motivoSemGta, setMotivoSemGta] = useState('');

  // Reabre limpo a cada compra (ajuste de estado durante a renderização, sem efeito)
  const chave = isOpen && compra ? compra.id : null;
  const [ultimaChave, setUltimaChave] = useState<string | null>(null);
  if (ultimaChave !== chave) {
    setUltimaChave(chave);
    if (chave) {
      const previsao: string | null = compra.data_chegada || null;
      const hoje = todayISO();
      // Previsão futura não vale como chegada: sugere hoje.
      setDataChegada(previsao && previsao <= hoje ? previsao : hoje);
      setModo('total');
      setPeso('');
      setPastoId('');
      setMortos(new Set());
      setConfirmaPeso(false);
      setGta('');
      setSemGta(false);
      setMotivoSemGta('');
    }
  }

  // Pastos da fazenda que recebe os animais. Sem isso a compra entrava sem pasto e a lotação
  // ficava zerada até alguém ir em Pastos > Associar.
  const fazendaDestino: string | null = compra?.fazenda_destino_id || compra?.fazenda_id || null;
  const { data: pastos = [] } = useQuery({
    queryKey: ['chegada_pastos', compra?.tenant_id, fazendaDestino],
    enabled: isOpen && !!compra && !!fazendaDestino,
    staleTime: 60 * 1000,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('pastos')
        .select('id, nome, area')
        .eq('tenant_id', compra.tenant_id)
        .eq('fazenda_id', fazendaDestino)
        .is('deleted_at', null)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string; area: number | null }[];
    },
  });

  // Animais da compra ainda no rebanho, para marcar quem morreu no transporte.
  const { data: animais = [], isLoading: carregandoAnimais } = useQuery({
    queryKey: ['chegada_animais', compra?.id],
    enabled: isOpen && !!compra,
    staleTime: 30 * 1000,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('animais')
        .select('id, brinco, sexo')
        .eq('tenant_id', compra.tenant_id)
        .eq('lote_compra_id', compra.id)
        .is('deleted_at', null)
        .in('status', ['A_CHEGAR', 'QUARENTENA', 'ATIVO'])
        .order('brinco')
        .limit(1000);
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; brinco: string; sexo: string | null }[];
    },
  });

  if (!compra) {
    return null;
  }

  const qtd = Number(compra.quantidade_cabecas) || 0;
  const vivos = Math.max(qtd - mortos.size, 0);
  const pesoCompra = Number(compra.peso_total_kg) || 0;
  // O peso de chegada é só dos animais vivos; a quebra compara com a parte deles no peso de origem.
  const pesoCompraDosVivos = qtd > 0 ? (pesoCompra * vivos) / qtd : pesoCompra;
  const totalChegada = pesoTotalDeChegada(modo, peso.replace(',', '.'), vivos);
  const quebra = calcularQuebraTransporte(pesoCompraDosVivos, totalChegada);
  const mediaChegada = totalChegada && vivos ? totalChegada / vivos : null;
  const alternarMorto = (id: string) =>
    setMortos((prev) => {
      const novo = new Set(prev);
      if (novo.has(id)) {
        novo.delete(id);
      } else {
        novo.add(id);
      }
      return novo;
    });
  const mediaForaFaixa = mediaChegada !== null && !pesoNaFaixa(mediaChegada, especieId);
  // PCT-18 (VIVO-02): ganho de peso ou perda acima de 10% quase sempre é erro de digitação ou de balança
  const pesoSuspeito = quebraPedeConfirmacao(quebra?.quebraPct) && !mediaForaFaixa;
  // PCT-18 (CPA-02): valor final pela base de peso combinada e/ou morte por conta do vendedor
  const basePeso: BasePeso = (compra.base_peso as BasePeso) || 'ORIGEM';
  const valorAtual = Number(compra.valor_total) || 0;
  const valorFinal = valorFinalNaChegada({
    forma: (compra.forma_negociacao as any) || null,
    precoNegociado: compra.preco_negociado != null ? Number(compra.preco_negociado) : null,
    precoArroba: compra.preco_arroba != null ? Number(compra.preco_arroba) : null,
    basePeso,
    quebraCombinadaPct:
      compra.quebra_combinada_pct != null ? Number(compra.quebra_combinada_pct) : null,
    morteTransportePor: compra.morte_por_conta === 'VENDEDOR' ? 'VENDEDOR' : 'COMPRADOR',
    valorOriginal: Number(compra.valor_original ?? compra.valor_total) || 0,
    cabecasCompradas: qtd,
    pesoOrigemKg: pesoCompra,
    pesoChegadaKg: totalChegada,
    mortos: mortos.size,
  });
  const valorMuda = valorFinal !== null && Math.abs(valorFinal - valorAtual) >= 0.01;
  const faltaPesoDestino = basePeso === 'DESTINO' && totalChegada === null;
  const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
  const dataCompra: string = compra.data_compra || '';
  const dataInvalida =
    !dataChegada || dataChegada > todayISO() || (!!dataCompra && dataChegada < dataCompra);
  const fimQuarentena = compra.exige_quarentena
    ? quarentenaAte(dataChegada, compra.dias_quarentena)
    : null;

  const gtaDaCompra = String(compra.gta_numero || compra.gta || '').trim();
  const faltaGta =
    !gtaDaCompra && (semGta ? motivoSemGta.trim().length < 10 : gta.trim().length === 0);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (
      dataInvalida ||
      mediaForaFaixa ||
      faltaPesoDestino ||
      faltaGta ||
      (pesoSuspeito && !confirmaPeso)
    ) {
      return;
    }
    onConfirm({
      dataChegada,
      pesoChegadaKg: totalChegada,
      pastoId: pastoId || null,
      mortos: [...mortos],
      valorFinal: valorMuda ? valorFinal : null,
      pesoConfirmado: pesoSuspeito && confirmaPeso,
      gtaNumero: !gtaDaCompra && !semGta ? gta.trim() || null : null,
      semGtaMotivo: !gtaDaCompra && semGta ? motivoSemGta.trim() || null : null,
    });
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title="Registrar chegada"
      subtitle={concordar(
        `Compra #${String(compra.id).slice(0, 8).toUpperCase()} · ${qtd} cabeça(s)`
      )}
      icon={CheckCircle}
      iconSubmit={CheckCircle}
      submitLabel="Confirmar chegada"
      loading={loading}
      submitDisabled={
        dataInvalida ||
        mediaForaFaixa ||
        faltaPesoDestino ||
        faltaGta ||
        (pesoSuspeito && !confirmaPeso)
      }
      submitDisabledHint={
        faltaGta
          ? 'Informe a GTA ou justifique a chegada sem ela'
          : 'Confira a data e o peso da chegada'
      }
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}>
        <div className="tauze-field-group">
          <label className="tauze-label">
            <Calendar size={14} /> Data da chegada
          </label>
          <input
            type="date"
            className="tauze-input"
            value={dataChegada}
            min={dataCompra || undefined}
            max={todayISO()}
            onChange={(e) => setDataChegada(e.target.value)}
          />
          {dataInvalida && (
            <span
              style={{ color: '#ef4444', fontSize: '12px', marginTop: '4px', display: 'block' }}
            >
              {!dataChegada
                ? 'Informe a data da chegada.'
                : dataChegada > todayISO()
                  ? 'A chegada não pode ser no futuro.'
                  : `A chegada não pode ser anterior à compra (${fmtBR(dataCompra)}).`}
            </span>
          )}
        </div>

        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="chegada-gta">
            <FileText size={14} /> GTA dos animais
          </label>
          {gtaDaCompra ? (
            <div style={{ fontSize: '13px' }}>GTA {gtaDaCompra}, informada na compra.</div>
          ) : (
            <>
              {semGta ? (
                <textarea
                  id="chegada-gta"
                  className="tauze-input"
                  rows={2}
                  placeholder="Por que chegaram sem GTA? (mínimo 10 letras)"
                  value={motivoSemGta}
                  onChange={(e) => setMotivoSemGta(e.target.value)}
                />
              ) : (
                <input
                  id="chegada-gta"
                  className="tauze-input"
                  placeholder="Número da GTA que acompanhou a carga"
                  value={gta}
                  onChange={(e) => setGta(e.target.value)}
                />
              )}
              <label
                style={{
                  display: 'flex',
                  gap: '8px',
                  alignItems: 'center',
                  fontSize: '12px',
                  marginTop: '6px',
                }}
              >
                <input
                  type="checkbox"
                  checked={semGta}
                  onChange={(e) => setSemGta(e.target.checked)}
                />
                Os animais chegaram sem GTA (a justificativa fica gravada na compra)
              </label>
            </>
          )}
        </div>

        <div
          style={{
            padding: '16px',
            borderRadius: '12px',
            background: 'hsl(var(--bg-main))',
            border: '1px solid hsl(var(--border))',
            display: 'flex',
            flexDirection: 'column',
            gap: '12px',
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
            <Scale size={16} style={{ color: '#10b981' }} />
            <span style={{ fontWeight: 700, fontSize: '13px' }}>Peso na chegada (opcional)</span>
          </div>
          <p style={{ margin: 0, fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
            Pesando o lote ao desembarcar, o sistema calcula a quebra de transporte e grava uma
            pesagem de chegada para cada animal (o peso do lote é rateado entre eles).
          </p>
          <div className="tauze-tab-group" style={{ alignSelf: 'flex-start' }}>
            {(
              [
                { id: 'total', label: 'Peso total (kg)' },
                { id: 'medio', label: 'Peso médio (kg/cab.)' },
              ] as const
            ).map((o) => (
              <button
                key={o.id}
                type="button"
                className={`tauze-tab-item ${modo === o.id ? 'active' : ''}`}
                onClick={() => setModo(o.id)}
              >
                {o.label}
              </button>
            ))}
          </div>
          <CampoNumero
            className="tauze-input"
            min="0"
            placeholder={modo === 'total' ? 'Ex: 53200' : 'Ex: 443'}
            value={peso}
            onChange={(e) => setPeso(e.target.value)}
          />

          {totalChegada !== null && (
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: 'repeat(3, 1fr)',
                gap: '8px',
                textAlign: 'center',
              }}
            >
              <div>
                <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                  Total chegada
                </div>
                <div style={{ fontWeight: 800 }}>{totalChegada.toLocaleString('pt-BR')} kg</div>
              </div>
              <div>
                <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                  Média/cabeça
                </div>
                <div style={{ fontWeight: 800 }}>
                  {mediaChegada
                    ? mediaChegada.toLocaleString('pt-BR', { maximumFractionDigits: 1 })
                    : '—'}{' '}
                  kg
                </div>
              </div>
              <div>
                <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                  Quebra de transporte
                </div>
                <div
                  style={{
                    fontWeight: 800,
                    color:
                      quebra && quebra.quebraPct > QUEBRA_ALERTA_PCT
                        ? '#ef4444'
                        : 'hsl(var(--text-main))',
                  }}
                >
                  {quebra
                    ? `${quebra.quebraPct.toLocaleString('pt-BR')}% (${quebra.quebraKg.toLocaleString('pt-BR')} kg)`
                    : pesoCompra > 0
                      ? '—'
                      : 'sem peso na compra'}
                </div>
              </div>
            </div>
          )}

          {mediaForaFaixa && (
            <span style={{ color: '#ef4444', fontSize: '12px', fontWeight: 600 }}>
              Média de {mediaChegada?.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg por
              cabeça fora da faixa aceita ({pesagemMinKg(especieId)} a 1500 kg). Confira o peso e se
              é total ou médio.
            </span>
          )}
          {quebra && quebra.quebraPct > QUEBRA_ALERTA_PCT && !mediaForaFaixa && (
            <span
              style={{
                color: '#b45309',
                fontSize: '12px',
                fontWeight: 600,
                display: 'flex',
                gap: '6px',
                alignItems: 'flex-start',
              }}
            >
              <AlertTriangle size={14} style={{ flexShrink: 0, marginTop: '1px' }} />
              Quebra acima de {QUEBRA_ALERTA_PCT}%: confira o peso informado antes de confirmar.
            </span>
          )}
          {quebra && (
            <span style={{ color: 'hsl(var(--text-muted))', fontSize: '12px' }}>
              Quebra esperada no transporte: {QUEBRA_ESPERADA.min} a {QUEBRA_ESPERADA.max}%.
              {quebra.quebraPct < 0 &&
                ` O lote chegou mais pesado que na balança de origem (ganho de ${Math.abs(quebra.quebraPct).toLocaleString('pt-BR')}%).`}
            </span>
          )}
          {pesoSuspeito && (
            <label
              style={{
                display: 'flex',
                gap: '8px',
                alignItems: 'flex-start',
                fontSize: '12px',
                fontWeight: 600,
                color: '#b45309',
              }}
            >
              <input
                type="checkbox"
                checked={confirmaPeso}
                onChange={(e) => setConfirmaPeso(e.target.checked)}
              />
              <span>
                Quebra de {quebra?.quebraPct.toLocaleString('pt-BR')}% fora do esperado. Confirmo o
                peso informado.
              </span>
            </label>
          )}
          {faltaPesoDestino && (
            <span style={{ color: '#ef4444', fontSize: '12px', fontWeight: 600 }}>
              Esta compra foi fechada pelo peso de chegada: informe o peso para calcular o valor.
            </span>
          )}
        </div>

        {(valorMuda || basePeso !== 'ORIGEM' || compra.morte_por_conta === 'VENDEDOR') && (
          <div
            style={{
              padding: '14px',
              borderRadius: '12px',
              background: 'hsl(var(--bg-main))',
              border: '1px solid hsl(var(--border))',
              fontSize: '12px',
              lineHeight: 1.6,
            }}
          >
            <div style={{ fontWeight: 700, fontSize: '13px', marginBottom: '4px' }}>
              Acerto do valor na chegada
            </div>
            <div style={{ color: 'hsl(var(--text-muted))' }}>
              {BASE_PESO_LABEL[basePeso]}
              {compra.morte_por_conta === 'VENDEDOR'
                ? ' · morte no transporte por conta do vendedor'
                : ''}
            </div>
            {valorFinal === null || !valorMuda ? (
              <div>
                Valor da compra: {brl(valorAtual)} (sem alteração até informar o peso e as mortes).
              </div>
            ) : (
              <div>
                Valor recalculado: <strong>{brl(valorFinal)}</strong> (era {brl(valorAtual)},
                diferença de {brl(valorFinal - valorAtual)}). As parcelas ainda abertas do vendedor,
                o custo por cabeça e a nota de entrada são ajustados ao confirmar.
              </div>
            )}
          </div>
        )}

        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="chegada-pasto">
            <MapPin size={14} /> Pasto de destino (opcional)
          </label>
          <select
            id="chegada-pasto"
            className="tauze-input"
            value={pastoId}
            onChange={(e) => setPastoId(e.target.value)}
          >
            <option value="">Definir depois, em Pastos</option>
            {pastos.map((p) => (
              <option key={p.id} value={p.id}>
                {p.nome}
                {p.area ? ` · ${Number(p.area).toLocaleString('pt-BR')} ha` : ''}
              </option>
            ))}
          </select>
          <span
            style={{
              fontSize: '12px',
              color: 'hsl(var(--text-muted))',
              marginTop: '4px',
              display: 'block',
            }}
          >
            {pastos.length === 0
              ? 'Nenhum pasto cadastrado nesta fazenda.'
              : 'Os animais já entram na lotação do pasto escolhido.'}
          </span>
        </div>

        <div
          style={{
            padding: '16px',
            borderRadius: '12px',
            background: 'hsl(var(--bg-main))',
            border: '1px solid hsl(var(--border))',
            display: 'flex',
            flexDirection: 'column',
            gap: '10px',
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
            <Skull size={16} style={{ color: '#ef4444' }} />
            <span style={{ fontWeight: 700, fontSize: '13px' }}>
              Mortes no transporte (marque, se houver)
            </span>
          </div>
          <div
            style={{
              maxHeight: '160px',
              overflowY: 'auto',
              display: 'flex',
              flexDirection: 'column',
              gap: '2px',
            }}
          >
            {carregandoAnimais && (
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                Carregando animais…
              </span>
            )}
            {animais.map((a) => (
              <label
                key={a.id}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  fontSize: '13px',
                  cursor: 'pointer',
                }}
              >
                <input
                  type="checkbox"
                  checked={mortos.has(a.id)}
                  onChange={() => alternarMorto(a.id)}
                />
                <span style={{ fontWeight: 700 }}>#{a.brinco}</span>
                {a.sexo && (
                  <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                    {a.sexo === 'F' ? 'fêmea' : 'macho'}
                  </span>
                )}
              </label>
            ))}
          </div>
          <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
            {mortos.size > 0
              ? `${mortos.size} recebe(m) baixa por morte na data da chegada · ${vivos} entram no rebanho. O custo da compra é absorvido pelos que chegaram vivos.`
              : 'Nenhuma marcada: todos chegaram vivos.'}
          </span>
        </div>

        {compra.exige_quarentena ? (
          <div
            style={{
              padding: '12px 14px',
              borderRadius: '10px',
              background: 'hsl(38 92% 50% / 0.1)',
              border: '1px solid hsl(38 92% 50% / 0.3)',
              fontSize: '12px',
              lineHeight: 1.5,
              display: 'flex',
              gap: '8px',
            }}
          >
            <FlaskConical size={16} style={{ color: '#f59e0b', flexShrink: 0 }} />
            <span>
              Esta compra exige quarentena sanitária: os animais continuam em QUARENTENA
              {fimQuarentena ? ` até ${fmtBR(fimQuarentena)}` : ''} e são liberados automaticamente
              (ATIVO) no fim do prazo.
            </span>
          </div>
        ) : (
          <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', lineHeight: 1.5 }}>
            Ao confirmar, os animais deixam de estar “A chegar” e entram no rebanho.
          </div>
        )}
      </div>
    </SidePanel>
  );
};
