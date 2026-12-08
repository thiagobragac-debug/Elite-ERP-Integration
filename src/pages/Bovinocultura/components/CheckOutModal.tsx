import React, { useState, useEffect, useMemo, useRef } from 'react';
import {
  Beef,
  CheckCircle2,
  ArrowRightCircle,
  AlertTriangle,
  Target,
  Scale,
  Calendar,
  TrendingUp,
  DollarSign,
  Clock,
  XCircle,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useNavigate } from 'react-router-dom';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { DateInput } from '../../../components/Form/DateInput';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { arrobasProduzidasPorAnimal, daysBetween, parseLocalDate } from '../../../utils/zootecnia';
import { getTodayStr } from '../../../utils/date';
import toast from 'react-hot-toast';

// Limites biológicos de saída do confinamento (bloqueantes).
const PESO_MAX_KG = 1500;
const GMD_MAX_KG_DIA = 5;

// Cabeças reais: animais vivos do lote (o relatório calcula); sem animal cadastrado no lote,
// a capacidade informada no check-in é só estimativa.
const cabecasDe = (pen: any): number =>
  Number(pen?.animais_base ?? pen?.capacidade_animais ?? 0) || 0;

interface CheckOutModalProps {
  isOpen: boolean;
  onClose: () => void;
  activePens: any[];
  onCheckOut: (data: any) => void;
  activeFarm?: any;
  /** Carência de abate ainda vigente no lote na data de saída. */
  onVerificarCarencia?: (
    loteId: string,
    dataFim: string
  ) => Promise<{ bloqueados: number; liberacao: string | null }>;
}

export const CheckOutModal: React.FC<CheckOutModalProps> = ({
  isOpen,
  onClose,
  activePens,
  onCheckOut,
  activeFarm,
  onVerificarCarencia,
}) => {
  const navigate = useNavigate();
  const { rendimentoCarcacaPct } = useParametrosPecuaria();
  const [selectedPenId, setSelectedPenId] = useState('');
  const [checkOutDate, setCheckOutDate] = useState(getTodayStr());
  const [finalWeight, setFinalWeight] = useState('');
  const [destination, setDestination] = useState('ABATE');
  const [gta, setGta] = useState('');
  const [loading, setLoading] = useState(false);
  const [step, setStep] = useState(1);
  // Lote do curral encerrado (o curral sai da lista ativa após o check-out).
  const [loteEncerradoId, setLoteEncerradoId] = useState<string | null>(null);
  // Abate com animal em carência: bloqueia o encerramento (o servidor também bloqueia).
  const [bloqueioCarencia, setBloqueioCarencia] = useState<string | null>(null);

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setStep(1);
      if (activePens.length === 1) {
        setSelectedPenId(activePens[0].id);
        setStep(2);
      } else {
        setSelectedPenId('');
      }
      setFinalWeight('');
      setGta('');
      setBloqueioCarencia(null);
    }
  }, [isOpen, activePens]);

  const selectedPen = activePens.find((p) => p.id === selectedPenId);
  const cabecasEstimadas = !!selectedPen?.animais_estimados;
  // Dia local (new Date('YYYY-MM-DD') é UTC e deslocava o DOF em 1 dia).
  const getDOF = (pen: any) => Math.max(0, daysBetween(pen.data_inicio, getTodayStr()) ?? 0);

  const submittingRef = useRef(false);

  const handleSubmit = async () => {
    // Trava síncrona: o estado `loading` só atualiza no próximo render e um duplo
    // clique disparava duas gravações.
    if (!selectedPenId || submittingRef.current) {
      return;
    }
    submittingRef.current = true;
    setLoading(true);
    try {
      setLoteEncerradoId(selectedPen?.lote_id ?? null);
      setBloqueioCarencia(null);
      if (destination === 'ABATE' && selectedPen?.lote_id && onVerificarCarencia) {
        let c: { bloqueados: number; liberacao: string | null };
        try {
          c = await onVerificarCarencia(selectedPen.lote_id, checkOutDate);
        } catch (e: any) {
          // Sem conseguir checar a carência não dá para liberar o abate "por omissão".
          toast.error(`Não foi possível verificar a carência de abate: ${e?.message || 'erro'}`);
          return;
        }
        if (c.bloqueados > 0) {
          setBloqueioCarencia(
            `${c.bloqueados} animal(is) do lote estão em carência de abate${
              c.liberacao ? ` (liberação em ${c.liberacao.split('-').reverse().join('/')})` : ''
            }. Aguarde a liberação ou escolha outro destino.`
          );
          return;
        }
      }
      await onCheckOut({
        id: selectedPenId,
        lote_id: selectedPen?.lote_id ?? null,
        data_fim: checkOutDate,
        peso_final: parseFloat(finalWeight),
        destino: destination,
        status: 'archived',
        // Sem peso de entrada não há GMD nem @ produzidas: grava vazio em vez de um
        // número absurdo (peso final ÷ dias) que viraria "histórico".
        gmd_realizado: fechamentoStats?.semPesoEntrada
          ? null
          : (fechamentoStats?.gmdRealizado ?? null),
        dof_real: fechamentoStats?.dofReal || 0,
        arrobas_produzidas: fechamentoStats?.semPesoEntrada
          ? null
          : (fechamentoStats?.arrobasProduzidas ?? null),
        // Sem CPD registrado o custo é DESCONHECIDO (null), não R$ 0,00.
        // Preferência: nutrição REALMENTE lançada para o lote durante o ciclo; sem ela,
        // estimativa CPD × dias × cabeças (do lote, ou a capacidade informada).
        custo_total_ciclo:
          Number(selectedPen.custoAcumulado) > 0
            ? Number(Number(selectedPen.custoAcumulado).toFixed(2))
            : selectedPen.cpd > 0
              ? selectedPen.cpd *
                (fechamentoStats?.dofReal || 0) *
                cabecasDe(selectedPen)
              : null,
        gta: gta || null,
      });
      setStep(3);
    } catch (err) {
      console.error(err);
    } finally {
      // eslint-disable-next-line require-atomic-updates
      submittingRef.current = false;
      setLoading(false);
    }
  };

  const fechamentoStats = useMemo(() => {
    if (!selectedPen || step !== 2) {
      return null;
    }

    // Para evitar divisão por zero, DOF mínimo = 1
    const dofReal = Math.max(1, daysBetween(selectedPen.data_inicio, checkOutDate) ?? 1);

    const pesoEntrada = Number(selectedPen.peso_entrada) || 0;
    const semPesoEntrada = pesoEntrada <= 0;
    const pesoSaida = parseFloat(finalWeight) || 0;
    const gmdRealizado = pesoSaida > 0 && !semPesoEntrada ? (pesoSaida - pesoEntrada) / dofReal : 0;

    const cabecas = cabecasDe(selectedPen);

    // Parâmetro configurável (antes lia activeFarm.rendimento_carcaca, campo
    // que nunca é preenchido, e caía sempre em 52).
    const rendimentoCarcaca = rendimentoCarcacaPct;
    // Arrobas Produzidas (ganho em @ de carcaça): carcaça de saída − carcaça de entrada, cada uma
    // com o seu rendimento. Antes: ganho de peso vivo × rendimento médio (subestimava ~25%).
    const arrobasProduzidas =
      pesoSaida > 0 && !semPesoEntrada
        ? arrobasProduzidasPorAnimal(pesoEntrada, pesoSaida, rendimentoCarcaca) * cabecas
        : 0;

    const isDateValid = checkOutDate >= selectedPen.data_inicio;
    // Saída futura não é check-out: é planejamento (e distorce DOF/GMD gravados).
    const isDateNotFuture = checkOutDate <= getTodayStr();
    const isWeightValid = pesoSaida >= pesoEntrada;
    // Limites biológicos BLOQUEANTES (antes 9999 kg só gerava aviso e gravava GMD de
    // 99 kg/dia). Aviso (não bloqueia) para a faixa suspeita.
    const isWeightReasonable = pesoSaida > 0 && pesoSaida <= PESO_MAX_KG;
    const isGmdPlausible = gmdRealizado <= GMD_MAX_KG_DIA;
    const gmdSuspeito =
      !semPesoEntrada && pesoSaida > 0 && (gmdRealizado > 2.5 || gmdRealizado < 0.3);

    return {
      dofReal,
      gmdRealizado,
      arrobasProduzidas,
      isDateValid,
      isDateNotFuture,
      isWeightValid,
      isWeightReasonable,
      isGmdPlausible,
      gmdSuspeito,
      semPesoEntrada,
      pesoSaida,
      pesoEntrada,
      rendimentoCarcaca,
    };
  }, [selectedPen, checkOutDate, finalWeight, step, activeFarm, rendimentoCarcacaPct]);

  const needsGta = destination === 'ABATE' || destination === 'VENDA';
  const hasValidGta = !needsGta || gta.trim().length > 0;

  const canSubmitStep2 = fechamentoStats
    ? fechamentoStats.isDateValid &&
      fechamentoStats.isDateNotFuture &&
      fechamentoStats.isWeightValid &&
      fechamentoStats.isWeightReasonable &&
      fechamentoStats.isGmdPlausible &&
      fechamentoStats.pesoSaida > 0 &&
      hasValidGta
    : false;

  const stats = selectedPen
    ? [
        {
          Icon: Beef,
          label: 'Cabeças',
          value: `${cabecasDe(selectedPen) || '—'}${cabecasEstimadas ? ' (estimado)' : ''}`,
        },
        { Icon: Clock, label: 'DOF', value: `${getDOF(selectedPen)} dias` },
        {
          Icon: Scale,
          label: 'Peso Ent.',
          value: selectedPen.peso_entrada ? `${selectedPen.peso_entrada} kg` : '—',
        },
        {
          Icon: TrendingUp,
          label: 'GMD',
          value: selectedPen.gmd_atual ? `${selectedPen.gmd_atual} kg/d` : '—',
        },
        {
          Icon: Calendar,
          label: 'Entrada',
          value: parseLocalDate(selectedPen.data_inicio)?.toLocaleDateString('pt-BR') ?? '—',
        },
        {
          Icon: DollarSign,
          label: 'CPD',
          value: selectedPen.cpd
            ? `R$ ${Number(selectedPen.cpd).toFixed(2)}${selectedPen.cpdOrigem === 'unidade' ? ' (média da unidade)' : ''}`
            : '—',
        },
      ]
    : [];

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        if (step === 1) {
          setStep(2);
        } else if (step === 2) {
          handleSubmit();
        } else {
          onClose();
        }
      }}
      title="Check-out de Lote"
      subtitle="Finalização de ciclo e movimentação de saída"
      icon={ArrowRightCircle}
      submitLabel={
        step === 1 ? 'Continuar para Dados de Saída' : step === 2 ? 'Confirmar Check-out' : 'Fechar'
      }
      submitDisabled={(step === 1 && !selectedPenId) || (step === 2 && !canSubmitStep2)}
      loading={loading}
    >
      {/* wrapper ocupa as 4 colunas do tauze-input-grid */}
      <div style={{ gridColumn: 'span 4' }}>
        <AnimatePresence mode="wait">
          {/* â”€â”€ STEP 1 â”€â”€ */}
          {step === 1 && (
            <motion.div
              key="step1"
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: -10 }}
              style={{ display: 'flex', gap: 16, width: '100%' }}
            >
              {/* â”€â”€â”€â”€ COLUNA ESQUERDA â€” lista de currais â”€â”€â”€â”€ */}
              <div style={{ width: 240, flexShrink: 0 }}>
                <p
                  style={{
                    fontSize: 11,
                    fontWeight: 700,
                    color: 'hsl(var(--text-muted))',
                    textTransform: 'uppercase',
                    letterSpacing: '0.06em',
                    marginBottom: 10,
                  }}
                >
                  Curral / Lote Ativo
                </p>
                <div
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    gap: 6,
                    maxHeight: 380,
                    overflowY: 'auto',
                  }}
                >
                  {activePens.length === 0 ? (
                    <p
                      style={{
                        textAlign: 'center',
                        padding: 20,
                        color: 'hsl(var(--text-muted))',
                        fontSize: 12,
                      }}
                    >
                      Nenhum curral ativo.
                    </p>
                  ) : (
                    activePens.map((pen) => {
                      const sel = selectedPenId === pen.id;
                      return (
                        <button
                          key={pen.id}
                          type="button"
                          onClick={() => setSelectedPenId(pen.id)}
                          style={{
                            padding: '10px 12px',
                            borderRadius: 12,
                            cursor: 'pointer',
                            textAlign: 'left',
                            border: `2px solid ${sel ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                            background: sel ? 'hsl(var(--brand)/0.07)' : 'hsl(var(--bg-card))',
                            transition: 'all 0.15s ease',
                            boxShadow: sel ? '0 0 0 3px hsl(var(--brand)/0.12)' : 'none',
                            display: 'flex',
                            flexDirection: 'column',
                            gap: 5,
                          }}
                        >
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'space-between',
                            }}
                          >
                            <span
                              style={{
                                fontSize: 13,
                                fontWeight: 800,
                                color: 'hsl(var(--text-main))',
                              }}
                            >
                              {pen.nome_curral}
                            </span>
                            {sel && (
                              <span
                                style={{
                                  width: 8,
                                  height: 8,
                                  borderRadius: '50%',
                                  background: 'hsl(var(--brand))',
                                }}
                              />
                            )}
                          </div>
                          <div
                            style={{
                              fontSize: 11,
                              color: 'hsl(var(--text-muted))',
                              fontWeight: 600,
                            }}
                          >
                            {pen.lotes?.nome || '—'}
                          </div>
                          <div style={{ display: 'flex', gap: 5 }}>
                            <span
                              style={{
                                display: 'inline-flex',
                                alignItems: 'center',
                                gap: 3,
                                fontSize: 10,
                                fontWeight: 700,
                                padding: '2px 6px',
                                background: 'hsl(var(--bg-main))',
                                borderRadius: 5,
                              }}
                            >
                              <Beef size={9} /> {cabecasDe(pen)} cab.
                            </span>
                            <span
                              style={{
                                display: 'inline-flex',
                                alignItems: 'center',
                                gap: 3,
                                fontSize: 10,
                                fontWeight: 700,
                                padding: '2px 6px',
                                background: 'hsl(var(--bg-main))',
                                borderRadius: 5,
                              }}
                            >
                              <Clock size={9} /> {getDOF(pen)}d
                            </span>
                          </div>
                        </button>
                      );
                    })
                  )}
                </div>
              </div>

              {/* â”€â”€â”€â”€ COLUNA DIREITA â€” detalhes (ocupa o restante) â”€â”€â”€â”€ */}
              <div style={{ flex: 1 }}>
                <p
                  style={{
                    fontSize: 11,
                    fontWeight: 700,
                    color: 'hsl(var(--text-muted))',
                    textTransform: 'uppercase',
                    letterSpacing: '0.06em',
                    marginBottom: 10,
                  }}
                >
                  Resumo do Lote
                </p>
                {!selectedPen ? (
                  <div
                    style={{
                      height: 260,
                      display: 'flex',
                      flexDirection: 'column',
                      alignItems: 'center',
                      justifyContent: 'center',
                      gap: 10,
                      border: '2px dashed hsl(var(--border))',
                      borderRadius: 14,
                      background: 'hsl(var(--bg-main))',
                    }}
                  >
                    <Target size={28} style={{ opacity: 0.2 }} />
                    <p
                      style={{
                        fontSize: 12,
                        fontWeight: 600,
                        color: 'hsl(var(--text-muted))',
                        textAlign: 'center',
                        maxWidth: 160,
                        lineHeight: 1.5,
                      }}
                    >
                      Selecione um curral ao lado para ver os detalhes
                    </p>
                  </div>
                ) : (
                  <motion.div
                    key={selectedPen.id}
                    initial={{ opacity: 0, y: 6 }}
                    animate={{ opacity: 1, y: 0 }}
                    style={{
                      borderRadius: 14,
                      border: '1.5px solid hsl(var(--brand)/0.25)',
                      background: 'hsl(var(--bg-card))',
                      overflow: 'hidden',
                      width: '100%',
                    }}
                  >
                    {/* Header */}
                    <div
                      style={{
                        padding: '12px 16px',
                        background: 'hsl(var(--brand))',
                        color: 'white',
                      }}
                    >
                      <div
                        style={{
                          fontSize: 9,
                          fontWeight: 800,
                          opacity: 0.75,
                          letterSpacing: '0.1em',
                          textTransform: 'uppercase',
                        }}
                      >
                        Curral Selecionado
                      </div>
                      <div style={{ fontSize: 17, fontWeight: 900, marginTop: 2 }}>
                        {selectedPen.nome_curral}
                      </div>
                      <div style={{ fontSize: 11, opacity: 0.8, marginTop: 1 }}>
                        Lote: {selectedPen.lotes?.nome || '—'}
                      </div>
                    </div>
                    {/* Stats grid */}
                    <div
                      style={{
                        padding: 12,
                        display: 'grid',
                        gridTemplateColumns: '1fr 1fr',
                        gap: 8,
                      }}
                    >
                      {stats.map(({ Icon, label, value }) => (
                        <div
                          key={label}
                          style={{
                            background: 'hsl(var(--bg-main))',
                            borderRadius: 10,
                            padding: '8px 10px',
                          }}
                        >
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              gap: 4,
                              fontSize: 10,
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              textTransform: 'uppercase',
                              letterSpacing: '0.04em',
                              marginBottom: 3,
                            }}
                          >
                            <Icon size={10} style={{ flexShrink: 0 }} />
                            <span>{label}</span>
                          </div>
                          <div
                            style={{
                              fontSize: 13,
                              fontWeight: 800,
                              color: 'hsl(var(--text-main))',
                            }}
                          >
                            {value}
                          </div>
                        </div>
                      ))}
                    </div>
                  </motion.div>
                )}
              </div>
            </motion.div>
          )}

          {/* â”€â”€ STEP 2 â”€â”€ */}
          {step === 2 && (
            <motion.div
              key="step2"
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: -10 }}
            >
              <div
                style={{
                  padding: '12px 16px',
                  background: 'hsl(var(--text-main))',
                  borderRadius: 14,
                  color: 'white',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 12,
                  marginBottom: 20,
                }}
              >
                <Target size={18} />
                <div>
                  <div style={{ fontSize: 10, fontWeight: 700, opacity: 0.65 }}>
                    FINALIZANDO CICLO
                  </div>
                  <div style={{ fontSize: 13, fontWeight: 800 }}>
                    {[selectedPen?.nome_curral, selectedPen?.lotes?.nome || 'Sem lote'].join(' • ')}
                  </div>
                </div>
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 18 }}>
                <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                  <label className="tauze-label">Data de Saída</label>
                  <DateInput
                    type="date"
                    className="tauze-input"
                    value={checkOutDate}
                    onChange={(e) => {
                      setCheckOutDate(e.target.value);
                      setBloqueioCarencia(null);
                    }}
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">Peso Médio Final (kg)</label>
                  <input
                    type="number"
                    className="tauze-input"
                    placeholder="0.0"
                    value={finalWeight}
                    onChange={(e) => setFinalWeight(e.target.value)}
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">Destino</label>
                  <SearchableSelect
                    value={destination}
                    onChange={(v: string) => {
                      setDestination(v);
                      setBloqueioCarencia(null);
                    }}
                    options={[
                      { value: 'ABATE', label: 'Frigorífico (Abate)' },
                      { value: 'PASTO', label: 'Recria/Pasto' },
                      { value: 'VENDA', label: 'Venda Direta' },
                      { value: 'OUTRO', label: 'Outro Destino' },
                    ]}
                  />
                </div>
                <div
                  style={{ gridColumn: 'span 2', fontSize: 12, color: 'var(--text-secondary)' }}
                >
                  {destination === 'PASTO'
                    ? 'Os animais saem do lote e voltam ao rebanho ativo (sem lote).'
                    : destination === 'ABATE'
                      ? 'Os animais continuam no lote até o romaneio de embarque. O abate é bloqueado se houver animal em carência.'
                      : 'Os animais não são alterados; atualize o status deles no módulo de animais.'}
                </div>
                {bloqueioCarencia && (
                  <div
                    role="alert"
                    style={{
                      gridColumn: 'span 2',
                      display: 'flex',
                      gap: 10,
                      padding: '12px 14px',
                      background: 'hsl(0 84% 60% / 0.08)',
                      border: '1px solid hsl(0 84% 60% / 0.35)',
                      borderRadius: 12,
                      color: 'hsl(0 84% 55%)',
                      fontSize: 12,
                      fontWeight: 700,
                    }}
                  >
                    <AlertTriangle size={16} style={{ flexShrink: 0 }} />
                    <span>{bloqueioCarencia}</span>
                  </div>
                )}
                {needsGta && (
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      Nº GTA <span style={{ color: 'hsl(0 84% 60%)' }}>*</span>
                    </label>
                    <input
                      type="text"
                      className="tauze-input"
                      placeholder="Ex: 123456"
                      value={gta}
                      onChange={(e) => setGta(e.target.value)}
                    />
                  </div>
                )}
                <div
                  style={{
                    gridColumn: 'span 2',
                    display: 'flex',
                    gap: 10,
                    padding: '12px 14px',
                    background: 'hsl(38 92% 50% / 0.05)',
                    border: '1px solid hsl(38 92% 50% / 0.2)',
                    borderRadius: 12,
                    color: 'hsl(38 92% 50%)',
                    fontSize: 12,
                    fontWeight: 600,
                  }}
                >
                  <AlertTriangle size={16} style={{ flexShrink: 0, marginTop: 1 }} />
                  <p>
                    Ao confirmar, o ciclo do curral será encerrado, ele ficará disponível para um
                    novo ciclo e o peso de saída será registrado como pesagem dos animais do lote.
                    O lote em si não é alterado.
                  </p>
                </div>
              </div>

              {/* DASHBOARD DE FECHAMENTO */}
              {fechamentoStats && fechamentoStats.pesoSaida > 0 && (
                <div
                  style={{
                    marginTop: '24px',
                    padding: '20px',
                    borderRadius: '14px',
                    background: canSubmitStep2
                      ? 'hsl(var(--brand) / 0.08)'
                      : 'hsl(0 84% 60% / 0.08)',
                    border: `1.5px dashed ${canSubmitStep2 ? 'hsl(var(--brand) / 0.4)' : 'hsl(0 84% 60% / 0.4)'}`,
                  }}
                >
                  <div
                    style={{
                      fontSize: 11,
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      marginBottom: 12,
                      letterSpacing: '0.05em',
                    }}
                  >
                    Resumo do Fechamento
                  </div>

                  {!canSubmitStep2 ? (
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                      {fechamentoStats.isDateValid && !fechamentoStats.isDateNotFuture && (
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 8,
                            color: 'hsl(0 84% 60%)',
                            fontSize: 13,
                            fontWeight: 700,
                          }}
                        >
                          <XCircle size={16} /> Data de saída não pode ser futura.
                        </div>
                      )}
                      {!fechamentoStats.isWeightReasonable && (
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 8,
                            color: 'hsl(0 84% 60%)',
                            fontSize: 13,
                            fontWeight: 700,
                          }}
                        >
                          <XCircle size={16} /> Peso final acima de{' '}
                          {PESO_MAX_KG.toLocaleString('pt-BR')} kg é inviável. Confira o valor
                          digitado.
                        </div>
                      )}
                      {fechamentoStats.isWeightReasonable && !fechamentoStats.isGmdPlausible && (
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 8,
                            color: 'hsl(0 84% 60%)',
                            fontSize: 13,
                            fontWeight: 700,
                          }}
                        >
                          <XCircle size={16} /> GMD de {fechamentoStats.gmdRealizado.toFixed(1)}{' '}
                          kg/dia é biologicamente inviável (limite {GMD_MAX_KG_DIA} kg/dia). Confira
                          a data e o peso.
                        </div>
                      )}
                      {!fechamentoStats.isDateValid && (
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 8,
                            color: 'hsl(0 84% 60%)',
                            fontSize: 13,
                            fontWeight: 700,
                          }}
                        >
                          <XCircle size={16} /> Data de saída não pode ser menor que a de entrada.
                        </div>
                      )}
                      {!fechamentoStats.isWeightValid && (
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 8,
                            color: 'hsl(0 84% 60%)',
                            fontSize: 13,
                            fontWeight: 700,
                          }}
                        >
                          <XCircle size={16} /> Peso Final não pode ser menor que o Peso de Entrada
                          ({fechamentoStats.pesoEntrada} kg).
                        </div>
                      )}
                      {!hasValidGta && (
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 8,
                            color: 'hsl(0 84% 60%)',
                            fontSize: 13,
                            fontWeight: 700,
                          }}
                        >
                          <XCircle size={16} /> GTA é obrigatória para o destino selecionado.
                        </div>
                      )}
                    </div>
                  ) : (
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
                      {/* Warnings biológicos não-bloqueantes */}
                      {(fechamentoStats.gmdSuspeito ||
                        fechamentoStats.semPesoEntrada ||
                        fechamentoStats.dofReal < 30) && (
                        <div
                          style={{
                            display: 'flex',
                            flexDirection: 'column',
                            gap: 6,
                            marginBottom: 8,
                          }}
                        >
                          {fechamentoStats.semPesoEntrada && (
                            <div
                              style={{
                                display: 'flex',
                                gap: 8,
                                color: 'hsl(38 92% 50%)',
                                fontSize: 12,
                                fontWeight: 700,
                              }}
                            >
                              <AlertTriangle size={14} style={{ marginTop: 1 }} />
                              Atenção: este curral não tem peso de entrada. GMD e arrobas produzidas
                              não serão calculados.
                            </div>
                          )}
                          {fechamentoStats.gmdSuspeito && (
                            <div
                              style={{
                                display: 'flex',
                                gap: 8,
                                color: 'hsl(38 92% 50%)',
                                fontSize: 12,
                                fontWeight: 700,
                              }}
                            >
                              <AlertTriangle size={14} style={{ marginTop: 1 }} />
                              Atenção: GMD de {fechamentoStats.gmdRealizado.toFixed(2)} kg/dia fora
                              da faixa usual (0,3 a 2,5). Confira peso e data.
                            </div>
                          )}
                          {fechamentoStats.dofReal < 30 && (
                            <div
                              style={{
                                display: 'flex',
                                gap: 8,
                                color: 'hsl(38 92% 50%)',
                                fontSize: 12,
                                fontWeight: 700,
                              }}
                            >
                              <AlertTriangle size={14} style={{ marginTop: 1 }} />
                              Atenção: Ciclo de terminação muito curto ({
                                fechamentoStats.dofReal
                              }{' '}
                              dias).
                            </div>
                          )}
                        </div>
                      )}

                      <div style={{ display: 'flex', gap: 16 }}>
                        <div
                          style={{
                            flex: 1,
                            background: 'hsl(var(--bg-card))',
                            padding: '14px',
                            borderRadius: '10px',
                            boxShadow: '0 4px 10px rgba(0,0,0,0.03)',
                          }}
                        >
                          <div
                            style={{
                              fontSize: 10,
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              marginBottom: 4,
                            }}
                          >
                            GMD REALIZADO
                          </div>
                          <div
                            style={{
                              fontSize: 20,
                              fontWeight: 900,
                              color:
                                fechamentoStats.gmdRealizado >= 1.5
                                  ? '#10b981'
                                  : fechamentoStats.gmdRealizado >= 1.0
                                    ? 'hsl(var(--brand))'
                                    : '#f59e0b',
                            }}
                          >
                            {fechamentoStats.gmdRealizado.toFixed(3)}{' '}
                            <span style={{ fontSize: 12, fontWeight: 700 }}>kg/d</span>
                          </div>
                        </div>
                        <div
                          style={{
                            flex: 1,
                            background: 'hsl(var(--bg-card))',
                            padding: '14px',
                            borderRadius: '10px',
                            boxShadow: '0 4px 10px rgba(0,0,0,0.03)',
                          }}
                        >
                          <div
                            style={{
                              fontSize: 10,
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              marginBottom: 4,
                            }}
                          >
                            ARROBAS PRODUZIDAS
                          </div>
                          <div
                            style={{
                              fontSize: 20,
                              fontWeight: 900,
                              color: 'hsl(var(--text-main))',
                            }}
                          >
                            +{fechamentoStats.arrobasProduzidas.toFixed(1)}{' '}
                            <span style={{ fontSize: 12, fontWeight: 700 }}>@</span>
                          </div>
                        </div>
                      </div>
                    </div>
                  )}
                </div>
              )}
            </motion.div>
          )}

          {/* â”€â”€ STEP 3 â”€â”€ */}
          {step === 3 && (
            <motion.div
              key="step3"
              initial={{ opacity: 0, scale: 0.9 }}
              animate={{ opacity: 1, scale: 1 }}
              style={{ textAlign: 'center', padding: '40px 0' }}
            >
              <div
                style={{
                  width: 72,
                  height: 72,
                  background: 'hsl(142 71% 45% / 0.12)',
                  borderRadius: '50%',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  margin: '0 auto 18px',
                }}
              >
                <CheckCircle2 size={36} style={{ color: 'hsl(142 71% 45%)' }} />
              </div>
              <h3
                style={{
                  fontSize: 20,
                  fontWeight: 900,
                  color: 'hsl(142 71% 45%)',
                  marginBottom: 6,
                }}
              >
                Check-out Realizado!
              </h3>
              <p style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
                Ciclo finalizado com sucesso.
              </p>
              <div
                style={{
                  margin: '22px auto 0',
                  maxWidth: 340,
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 10,
                  textAlign: 'left',
                  fontSize: 12.5,
                  color: 'hsl(var(--text-muted))',
                }}
              >
                {(destination === 'ABATE' || destination === 'VENDA') && (
                  <>
                    <p>
                      Próximo passo: registre o <b>romaneio de embarque</b> (comprador, preço e
                      carência). Os animais continuam no lote até lá.
                    </p>
                    <button
                      type="button"
                      className="primary-btn"
                      onClick={() => {
                        onClose();
                        navigate(
                          loteEncerradoId
                            ? `/bovinocultura/romaneios?lote=${loteEncerradoId}`
                            : '/bovinocultura/romaneios'
                        );
                      }}
                    >
                      Ir para Embarques & Romaneios
                    </button>
                  </>
                )}
                {destination === 'OUTRO' && (
                  <>
                    <p>
                      Os animais não foram alterados. Atualize o status deles no módulo de animais.
                    </p>
                    <button
                      type="button"
                      className="primary-btn"
                      onClick={() => {
                        onClose();
                        navigate('/bovinocultura/animal');
                      }}
                    >
                      Ir para Animais
                    </button>
                  </>
                )}
                <p>
                  Se o lote tinha animais, o peso de saída foi registrado em cada um como{' '}
                  <b>estimativa</b> a partir da média informada. Para o peso real de cada animal,
                  ajuste as pesagens do dia em Pesagens & GMD.
                </p>
                <button
                  type="button"
                  className="secondary-btn"
                  onClick={() => {
                    onClose();
                    navigate('/bovinocultura/pesagem');
                  }}
                >
                  Ir para Pesagens & GMD
                </button>
              </div>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </SidePanel>
  );
};
