import { quantia } from '../../utils/format';
import { lerComSinal, semSinalAgora } from '../../lib/conexao';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useRef } from 'react';
import { CampoNumero } from '../../components/Form/CampoNumero';
import { SidePanel } from '../Layout/SidePanel';
import {
  Scale,
  Layers,
  Calendar,
  ChevronDown,
  CheckCircle2,
  AlertTriangle,
  TrendingUp,
  Loader2,
  Award,
  Download,
  Upload,
  ArrowDown,
  BarChart2,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { SearchableSelect } from '../Forms/SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import { useConfirm } from '../../contexts/ConfirmContext';
import toast from 'react-hot-toast';
import { useScale } from '../../contexts/ScaleContext';
import { chunk } from '../../utils/supabasePaging';
import { usuarioAtualId } from '../../lib/offlineJobHandlers';
import {
  executarSessaoCurral,
  marcasDeOutrosAnimais,
  pesagemJaEntrou,
} from '../../lib/sessaoCurral';
import { SessaoCurralPanel } from './SessaoCurralPanel';
import { TrocarBrincoCurral } from './TrocarBrincoCurral';
import {
  SANITARIO_VAZIO,
  TIPOS_PESAGEM,
  agruparRemanejamentos,
  destinoPorFaixa,
  eccValido,
  faixaValida,
  gmdDoPar,
  montarItensSanitarios,
  resumirOperacoes,
  rotuloFaixa,
  textoGmdAjustado,
  textoOperacao,
  type FaixaApartacao,
  type ResumoSessao,
  type SanitarioSessao,
  type TipoPesagem,
  validarSessaoCurral,
} from '../../utils/curral';
import { withTimeout } from '../../lib/offlineJobs';
import {
  COLUNAS_ANIMAL_PESAGEM,
  buscarAnimaisPesaveis,
  chaveCachePesagemAnimais,
  chaveCachePesagemLotes,
  montarLinhasPesagem,
  type EscopoPesagem,
  type WeightRow,
} from '../../lib/pesagemCampo';
import { cacheGet, cacheSet, fmtSalvoEm } from '../../lib/offlineCache';
import {
  apagarRascunhoPesagem,
  aplicarRascunhoPesagem,
  guardarRascunhoPesagem,
  lerRascunhoPesagem,
  quantasDigitadas,
} from '../../lib/rascunhoPesagem';
import { ATRIBUTO_SAIR, useRascunhoNoPainel } from '../Layout/painelContexto';
import { chipDaLeitura, localizarAnimalPorLeitura } from '../../utils/leituraBastao';
import { soDigitos } from '../../utils/sisbov';
import {
  FILTRO_ANIMAL_PESAVEL,
  GMD_MAX_PLAUSIVEL,
  arrobasCarcaca,
  classifyVariation,
  getCarcassYield,
  metaAbateKg,
  elegivelAbate,
  limitesDePesagem,
  isGmdImplausivel,
  parseLocalDate,
  parsePeso,
  projectDaysToTarget,
} from '../../utils/zootecnia';
import './BatchWeightModal.css';
import { hojeBrasilia } from '../../utils/date';

interface BatchWeightModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSaveSuccess: () => void;
}

/** dd/mm/aaaa a partir de 'AAAA-MM-DD' (sem deslocamento de fuso). */
function fmtDia(iso: string): string {
  return parseLocalDate(iso)?.toLocaleDateString('pt-BR') ?? iso;
}

/** Data local de hoje (YYYY-MM-DD); usada em initializer/handlers, nunca no render puro. */
function todayLocalISO(): string {
  return hojeBrasilia();
}

const thCurral: React.CSSProperties = {
  padding: '10px 8px',
  fontSize: '11px',
  fontWeight: 900,
  color: 'hsl(var(--text-muted))',
  textAlign: 'center',
};

export const BatchWeightModal: React.FC<BatchWeightModalProps> = ({
  isOpen,
  onClose,
  onSaveSuccess,
}) => {
  const { confirm } = useConfirm();
  const { activeFarm, activeTenantId, isGlobalMode } = useTenant();
  const { applyFarmFilter } = useFarmFilter();
  const { pesoBoiGordo, quebraJejumPct } = useParametrosPecuaria();
  const { state: scaleState } = useScale();
  const [lots, setLots] = useState<any[]>([]);
  const [selectedLoteId, setSelectedLoteId] = useState<string>('');
  const [defaultDate, setDefaultDate] = useState<string>(() => todayLocalISO());
  const [defaultObservation, setDefaultObservation] = useState<string>('');

  const [rows, setRows] = useState<WeightRow[]>([]);
  const [loadingLots, setLoadingLots] = useState(false);
  const [loadingAnimals, setLoadingAnimals] = useState(false);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [activeTab, setActiveTab] = useState<'manual' | 'planilha' | 'smart'>('manual');
  const [showSummary, setShowSummary] = useState(false);
  // o resumo nasce no fim da área rolável: sem rolar até ele, o "Salvar" parece não fazer nada
  const resumoRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (showSummary) {
      resumoRef.current?.scrollIntoView?.({ behavior: 'smooth', block: 'nearest' });
    }
  }, [showSummary]);

  // REB-34: condição da pesagem (vale para a sessão toda)
  const [tipoPesagem, setTipoPesagem] = useState<TipoPesagem>('ROTINA');
  const [emJejumSessao, setEmJejumSessao] = useState(false);
  // REB-35: "Nesta passada"
  const [faixas, setFaixas] = useState<FaixaApartacao[]>([]);
  const [sanitario, setSanitario] = useState<SanitarioSessao>(SANITARIO_VAZIO);
  const [metodoCastracao, setMetodoCastracao] = useState('CIRURGICA');
  const [loteDesmamaId, setLoteDesmamaId] = useState('');
  const [resumo, setResumo] = useState<ResumoSessao | null>(null);
  const [brincoTroca, setBrincoTroca] = useState<WeightRow | null>(null);
  /** Chave da sessão: a mesma em todas as tentativas de salvar (remanejamento não duplica). */
  const sessaoIdRef = useRef<string | null>(null);
  /** O que a sessão já gravou ou pôs na fila: salvar de novo não repete (G1). */
  const feitasRef = useRef(new Set<string>());

  // Smart Corral States
  const [activeFocusedIndex, setActiveFocusedIndex] = useState<number | null>(null);
  const [rfidSearch, setRfidSearch] = useState('');
  const [buscandoLeitura, setBuscandoLeitura] = useState(false);

  // Track which row is being typed (for visual state)
  const [focusedIndex, setFocusedIndex] = useState<number | null>(null);

  /**
   * ÚNICO ponto de cálculo por linha (digitação, planilha CSV, balança e troca de
   * data usam o mesmo): GMD, variação, arrobas de carcaça, faixa e projeção de abate.
   * Antes eram 4 cópias divergentes, e o peso vindo da balança nem era recalculado.
   */
  const recalcRow = (row: WeightRow, date: string): WeightRow => {
    const w = parsePeso(row.newWeight);
    if (isNaN(w) || w <= 0) {
      return {
        ...row,
        evolucao: 0,
        gmd: 0,
        hasGmd: false,
        gmdAjustado: false,
        isTypoWarning: false,
        isTimeTravelWarning: false,
        dateError: null,
        outOfRange: false,
        arrobas: 0,
        diasParaAbate: null,
        isAbate: false,
      };
    }
    // Mesmas regras do servidor (trigger de pesagens): nada no futuro nem antes da entrada.
    const dateError =
      date && date > todayLocalISO()
        ? 'Data futura'
        : date && row.entrada && date < row.entrada
          ? `Anterior à entrada (${fmtDia(row.entrada)})`
          : null;
    const lastDay = row.lastDate ? String(row.lastDate).split('T')[0] : null;
    const isTimeTravel = !!lastDay && !!date && date < lastDay;
    // Pesagem antiga (histórico) não é comparada com o peso de uma data posterior.
    const limits = limitesDePesagem(row.categoria, isTimeTravel ? 0 : row.lastWeight);
    const hasLast = row.lastWeight > 0;
    const diff = hasLast ? w - row.lastWeight : 0;
    // REB-34: par que mistura peso cheio e peso em jejum → converte o cheio (GMD "ajustado").
    const par =
      hasLast && !isTimeTravel
        ? gmdDoPar(
            {
              pesoAtual: w,
              jejumAtual: emJejumSessao,
              pesoAnterior: row.lastWeight,
              jejumAnterior: !!row.lastEmJejum,
              dataAtual: date,
              dataAnterior: row.lastDate,
            },
            quebraJejumPct
          )
        : { gmd: null, ajustado: false };
    const gmdVal = par.gmd;
    const variation =
      hasLast && !isTimeTravel ? classifyVariation((diff / row.lastWeight) * 100) : 'ok';
    // Meta de abate: a mesma da lista e do dossiê (Configurações, ajustada por sexo e raça)
    const target = metaAbateKg(row.raca, row.sexo, pesoBoiGordo);
    const days = projectDaysToTarget(w, target, gmdVal);

    return {
      ...row,
      evolucao: diff,
      gmd: gmdVal ?? 0,
      hasGmd: gmdVal !== null,
      gmdAjustado: par.ajustado,
      // Variação > 30% OU GMD impossível (ex.: +350 kg em 1 dia): exige confirmação explícita
      isTypoWarning: variation === 'confirm' || isGmdImplausivel(gmdVal),
      isTimeTravelWarning: isTimeTravel,
      dateError,
      outOfRange: w < limits.min || w > limits.max,
      arrobas: arrobasCarcaca(w, getCarcassYield(row.raca)),
      diasParaAbate: days,
      isAbate: days === 0 && elegivelAbate(row),
    };
  };

  useEffect(() => {
    if (!defaultDate) {
      return;
    }
    queueMicrotask(() => {
      setRows((prev) => prev.map((row) => recalcRow(row, defaultDate)));
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [defaultDate]);

  // Trocar "em jejum" (ou a quebra) muda o GMD ajustado de todas as linhas já digitadas.
  useEffect(() => {
    queueMicrotask(() => {
      setRows((prev) => prev.map((row) => recalcRow(row, defaultDate)));
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [emJejumSessao, quebraJejumPct]);

  // Balança conectada no Curral Smart: o cursor fica no campo do bastão (lê → pesa → próximo).
  useEffect(() => {
    if (!isOpen || activeTab !== 'smart' || scaleState.status !== 'CONNECTED' || loadingAnimals) {
      return;
    }
    const t = setTimeout(() => document.getElementById('leitura-bastao')?.focus(), 150);
    return () => clearTimeout(t);
  }, [isOpen, activeTab, scaleState.status, loadingAnimals]);

  // Auto-fill linha ativa quando balança envia novo peso.
  // focusedIndex rastreia qual input de peso o operador clicou por último.
  // Só aplica peso ESTÁVEL (leituras consecutivas iguais) e só UMA vez por pesagem
  // (stableSeq). Antes qualquer leitura instável preenchia a linha e, ao focar outra
  // linha, o último peso era copiado para ela (o efeito reexecutava por causa do foco).
  const lastAppliedSeqRef = useRef(scaleState.stableSeq);
  /** Peso estável que já foi para alguma linha: não vale para o próximo animal lido pelo bastão. */
  const usadoSeqRef = useRef(0);
  useEffect(() => {
    if (!isOpen || scaleState.status !== 'CONNECTED') {
      // marca como consumido: ao reabrir, um peso antigo não é aplicado
      lastAppliedSeqRef.current = scaleState.stableSeq;
      return;
    }
    if (scaleState.stableWeight === null || scaleState.stableSeq === lastAppliedSeqRef.current) {
      return;
    }
    // Preferência: focusedIndex (input clicado) → activeFocusedIndex (modo smart corral)
    const targetIdx = focusedIndex ?? activeFocusedIndex;
    if (targetIdx === null || targetIdx < 0) {
      // sem linha-alvo: descarta (não guarda "pendente" — aplicaria o peso do animal
      // anterior na próxima linha focada)
      lastAppliedSeqRef.current = scaleState.stableSeq;
      return;
    }
    lastAppliedSeqRef.current = scaleState.stableSeq;
    usadoSeqRef.current = scaleState.stableSeq;
    const newWeight = scaleState.stableWeight.toFixed(1);
    queueMicrotask(() => {
      // Peso entregue: o próximo só entra na linha do próximo animal lido ou clicado.
      setActiveFocusedIndex(null);
      setRows((prev) => {
        if (targetIdx >= prev.length) {
          return prev;
        }
        const updated = [...prev];
        // Recalcula GMD/arrobas/faixa também para o peso que veio da balança
        updated[targetIdx] = recalcRow(
          { ...updated[targetIdx], newWeight, origem: 'BALANCA' },
          defaultDate
        );
        return updated;
      });
      // Pesou: o cursor volta ao campo do bastão para o próximo animal.
      setTimeout(() => document.getElementById('leitura-bastao')?.focus(), 120);
    });
  }, [
    scaleState.stableSeq,
    scaleState.stableWeight,
    scaleState.status,
    isOpen,
    focusedIndex,
    activeFocusedIndex,
  ]);

  const escopoPesagem: EscopoPesagem = {
    tenantId: activeTenantId as string,
    farmId: activeFarm?.id,
    isGlobalMode,
  };

  const fetchLots = async () => {
    setLoadingLots(true);
    try {
      const { data, error } = await applyFarmFilter(
        supabase
          .from('lotes')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .eq('status', 'ATIVO')
      );
      if (error) {
        throw error;
      }
      setLots(data || []);
      cacheSet(chaveCachePesagemLotes(escopoPesagem), data || []);
    } catch (err) {
      console.error('Error fetching lots for batch modal:', err);
      // Sem sinal: usa a última lista de lotes salva neste aparelho.
      const salvo = await cacheGet<any[]>(chaveCachePesagemLotes(escopoPesagem));
      if (salvo) {
        setLots(salvo.data);
      }
    } finally {
      setLoadingLots(false);
    }
  };

  /** Chave do cache da lista de pesagem (por tenant, fazenda e lote). */
  const chaveCacheAnimais = (loteId: string) => chaveCachePesagemAnimais(escopoPesagem, loteId);

  /** Invalida respostas atrasadas: só a última busca (ou o cache) pode preencher a grade. */
  const animalsSeqRef = useRef(0);

  /** O que foi digitado fica no aparelho a cada tecla: aba fechada, recarga ou troca de lote não apagam. */
  const rascunhoAvisadoRef = useRef(false);
  const guardarDigitado = (linhas: WeightRow[] = rows) => {
    if (!activeTenantId || linhas.length === 0) {
      return;
    }
    const guardou = guardarRascunhoPesagem(activeTenantId, activeFarm?.id, linhas, {
      data: defaultDate,
      observacao: defaultObservation,
      tipo: tipoPesagem,
      emJejum: emJejumSessao,
      sessaoId: sessaoIdRef.current,
      feitas: [...feitasRef.current],
    });
    if (!guardou) {
      toast.error('Memória do aparelho cheia: salve os pesos antes de sair desta tela.', {
        id: 'rascunho-pesagem-cheio',
      });
    }
  };

  useEffect(() => {
    if (isOpen && !loadingAnimals) {
      guardarDigitado();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [rows, defaultDate, defaultObservation, tipoPesagem, emJejumSessao, isOpen, loadingAnimals]);

  useRascunhoNoPainel(isOpen, {
    guardar: guardarDigitado,
    descartar: () => apagarRascunhoPesagem(activeTenantId as string, activeFarm?.id),
  });

  /** Mostra os animais já com o que tinha sido digitado antes. */
  const porNaGrade = (linhas: WeightRow[], loteId: string) => {
    const rascunho = lerRascunhoPesagem(activeTenantId as string, activeFarm?.id);
    if (!rascunho) {
      setRows(linhas);
      return;
    }
    const volta = aplicarRascunhoPesagem(linhas, rascunho);
    if (volta.devolvidas === 0) {
      setRows(linhas);
      if (!loteId) {
        // Lista completa e ninguém do rascunho nela (saíram do rebanho): não há o que devolver.
        apagarRascunhoPesagem(activeTenantId as string, activeFarm?.id);
      }
      return;
    }
    sessaoIdRef.current = rascunho.sessaoId;
    feitasRef.current = new Set([...feitasRef.current, ...(rascunho.feitas ?? [])]);
    setDefaultDate(rascunho.data);
    setDefaultObservation(rascunho.observacao);
    setTipoPesagem(rascunho.tipo as TipoPesagem);
    setEmJejumSessao(rascunho.emJejum);
    setRows(volta.rows.map((r) => recalcRow(r, rascunho.data)));
    if (!rascunhoAvisadoRef.current) {
      rascunhoAvisadoRef.current = true;
      toast(
        concordar(
          `Recuperamos o que faltava salvar de ${volta.devolvidas} animal(is), de ${fmtSalvoEm(rascunho.salvoEm)}, com data ${fmtDia(rascunho.data)}.`
        ),
        { icon: '📝', duration: 7000 }
      );
    }
  };

  const carregarAnimaisDoCache = async (loteId: string, motivo: string): Promise<boolean> => {
    const salvo = await cacheGet<WeightRow[]>(chaveCacheAnimais(loteId));
    if (!salvo || salvo.data.length === 0) {
      return false;
    }
    porNaGrade(salvo.data, loteId);
    toast(
      `📵 ${motivo}: usando a lista salva em ${fmtSalvoEm(salvo.savedAt)}. Os "pesos anteriores" podem estar desatualizados; o que você digitar é enviado quando houver sinal.`,
      { duration: 9000 }
    );
    return true;
  };

  /** Linhas da grade a partir dos animais (mesma montagem do preparo do campo). */
  const montarLinhas = async (animData: any[]): Promise<WeightRow[]> => {
    const { linhas, invalidos } = await montarLinhasPesagem(activeTenantId as string, animData);
    if (invalidos > 0) {
      toast(concordar(`${invalidos} animal(is) com brinco inválido foram ocultados da listagem.`), {
        icon: '⚠️',
      });
    }
    return linhas;
  };

  const fetchAnimals = async (loteId: string) => {
    const seq = ++animalsSeqRef.current;
    setLoadingAnimals(true);
    // Aparelho sabidamente sem rede: nem tenta o servidor (o cliente refaria a busca 3x, ~8 s).
    if (semSinalAgora()) {
      const usouCache = await carregarAnimaisDoCache(loteId, 'Sem conexão');
      if (usouCache) {
        if (seq === animalsSeqRef.current) {
          setLoadingAnimals(false);
        }
        return;
      }
    }
    // Sinal ruim "trava" em vez de falhar: após 25 s segue com a lista salva no aparelho.
    const timer = window.setTimeout(() => {
      if (seq === animalsSeqRef.current) {
        animalsSeqRef.current++;
        carregarAnimaisDoCache(loteId, 'Conexão lenta').finally(() => setLoadingAnimals(false));
      }
    }, 25000);
    try {
      // Paginado: o Supabase corta SELECT em 1.000 linhas (rebanhos maiores perdiam
      // animais e "peso anterior"). Só animais ainda pesáveis (status em MAIÚSCULAS).
      const animData = await lerComSinal(() => buscarAnimaisPesaveis(escopoPesagem, loteId));

      if (animData && animData.length > 0) {
        const initialRows = await montarLinhas(animData);
        if (seq === animalsSeqRef.current) {
          porNaGrade(initialRows, loteId);
          cacheSet(chaveCacheAnimais(loteId), initialRows);
        }
      } else if (seq === animalsSeqRef.current) {
        setRows([]);
      }
    } catch (err: any) {
      console.error('Error fetching animals in batch:', err);
      if (seq === animalsSeqRef.current) {
        const usouCache = await carregarAnimaisDoCache(loteId, 'Sem conexão com o servidor');
        if (!usouCache) {
          toast.error(
            `Não foi possível carregar os animais: ${err?.message || 'erro desconhecido'}`
          );
        }
      }
    } finally {
      window.clearTimeout(timer);
      if (seq === animalsSeqRef.current) {
        setLoadingAnimals(false);
      }
    }
  };

  useEffect(() => {
    // adiado p/ microtask: evita setState síncrono no effect
    queueMicrotask(() => {
      if (isOpen && activeTenantId) {
        rascunhoAvisadoRef.current = false;
        fetchLots();
        fetchAnimals('');
        // Auto-switch to smart tab if scale is already connected via ScaleContext
        if (scaleState.status === 'CONNECTED') {
          setActiveTab('smart');
        } else {
          setActiveTab('manual');
        }
      } else {
        setSelectedLoteId('');
        setRows([]);
        setShowSummary(false);
        setResumo(null);
        setFaixas([]);
        setSanitario(SANITARIO_VAZIO);
        setLoteDesmamaId('');
        setTipoPesagem('ROTINA');
        setEmJejumSessao(false);
        setBrincoTroca(null);
        sessaoIdRef.current = null;
        feitasRef.current = new Set();
        // A data escolhida numa sessão não pode vazar para a próxima abertura.
        setDefaultDate(todayLocalISO());
      }
    });
  }, [isOpen, activeFarm, activeTenantId]);

  const handleLoteChange = (val: string) => {
    const digitados = quantasDigitadas(rows);
    if (digitados > 0) {
      // Mesma sessão: os pesos voltam sozinhos, sem aviso de recuperação.
      rascunhoAvisadoRef.current = true;
      guardarDigitado();
      toast(
        concordar(
          `${digitados} animal(is) já preenchidos continuam guardados. Só são salvos os que estão na lista.`
        ),
        { duration: 6000 }
      );
    }
    setSelectedLoteId(val);
    fetchAnimals(val);
  };

  const handleWeightChange = (index: number, val: string) => {
    // Sem toast a cada tecla (digitar "4" de "450" disparava erro de "peso muito baixo"):
    // a faixa é sinalizada na linha e validada ao salvar.
    const newRows = [...rows];
    newRows[index] = recalcRow(
      { ...newRows[index], newWeight: val, origem: 'MANUAL' },
      defaultDate
    );
    setRows(newRows);
  };

  // #3 â€” Keyboard navigation with auto-advance
  const handleKeyDown = (e: React.KeyboardEvent<HTMLInputElement>, index: number) => {
    if (e.key === 'Enter' || e.key === 'ArrowDown') {
      e.preventDefault();
      const nextInput = document.getElementById(
        `weight-input-${index + 1}`
      ) as HTMLInputElement | null;
      if (nextInput) {
        nextInput.focus();
        nextInput.select();
        nextInput.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      }
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      const prevInput = document.getElementById(
        `weight-input-${index - 1}`
      ) as HTMLInputElement | null;
      if (prevInput) {
        prevInput.focus();
        prevInput.select();
        prevInput.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      }
    }
  };

  /** Leva a leitura para a linha do animal. */
  const irParaLinha = (indice: number) => {
    setRfidSearch('');
    setActiveFocusedIndex(indice);
    const balanca = scaleState.status === 'CONNECTED';
    if (balanca) {
      // Curral com balança: lê → pesa → próximo, sem tirar o cursor do campo do bastão.
      // Peso já estável na balança e ainda não usado é deste animal; senão a linha espera o próximo.
      const { stableWeight, stableSeq, currentWeight } = scaleState;
      if (
        stableWeight !== null &&
        stableWeight > 0 &&
        stableSeq !== usadoSeqRef.current &&
        currentWeight !== null &&
        Math.abs(currentWeight - stableWeight) < 0.5
      ) {
        usadoSeqRef.current = stableSeq;
        setRows((prev) =>
          prev.map((r, i) =>
            i === indice
              ? recalcRow(
                  { ...r, newWeight: stableWeight.toFixed(1), origem: 'BALANCA' },
                  defaultDate
                )
              : r
          )
        );
        setActiveFocusedIndex(null);
      }
    }
    setTimeout(() => {
      const linha = document.getElementById(`weight-input-${indice}`) as HTMLInputElement | null;
      linha?.scrollIntoView({ behavior: 'smooth', block: 'center' });
      if (balanca) {
        document.getElementById('leitura-bastao')?.focus();
      } else if (linha) {
        linha.focus();
        linha.select();
      }
    }, 100);
  };

  /** Animal que não está na grade: procura no rebanho e oferece incluir nesta pesagem. */
  const buscarForaDaGrade = async (texto: string) => {
    const chip = chipDaLeitura(texto);
    let q = supabase
      .from('animais')
      .select(`${COLUNAS_ANIMAL_PESAGEM}, lotes(nome)`)
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .or(FILTRO_ANIMAL_PESAVEL);
    if (!isGlobalMode && activeFarm?.id) {
      q = q.or(`fazenda_id.eq.${activeFarm.id},fazenda_id.is.null`);
    }
    q = chip
      ? // O chip é gravado com ou sem espaços ("076 0000 1234 5678").
        q.ilike(
          'brinco_eletronico',
          `%${chip.slice(0, 3)}%${chip.slice(3, 7)}%${chip.slice(7, 11)}%${chip.slice(11)}%`
        )
      : q.ilike('brinco', texto.trim().replace(/[\\%_]/g, '\\$&'));
    const { data, error } = await q.limit(5);
    if (error) {
      throw error;
    }
    return ((data || []) as any[]).filter((a) => !chip || soDigitos(a.brinco_eletronico) === chip);
  };

  const handleRfidScan = async () => {
    const texto = rfidSearch.trim();
    if (!texto || buscandoLeitura) {
      return;
    }
    const local = localizarAnimalPorLeitura(rows, texto);
    if (local.tipo === 'varios') {
      toast.error(
        `"${texto}" corresponde a ${quantos(local.quantidade, 'animal', 'animais')}. Digite o brinco completo.`
      );
      return;
    }
    if (local.tipo === 'achou') {
      irParaLinha(local.indice);
      return;
    }

    setBuscandoLeitura(true);
    try {
      const achados = await buscarForaDaGrade(texto);
      if (achados.length === 0) {
        toast.error(
          chipDaLeitura(texto)
            ? `Nenhum animal do rebanho tem o chip ${texto}. Confira a leitura ou cadastre o brinco eletrônico no animal.`
            : `Brinco "${texto}" não encontrado nesta lista nem no rebanho.`
        );
        return;
      }
      if (achados.length > 1) {
        toast.error(
          `Há ${quantos(achados.length, 'animal', 'animais')} com o brinco "${texto}" em fazendas diferentes. Escolha a fazenda ou leia o chip.`
        );
        return;
      }
      const animal = achados[0];
      // Lista salva no aparelho antes desta versão não tem o chip: o animal pode já estar na grade.
      const jaNaGrade = rows.findIndex((r) => r.animal_id === animal.id);
      if (jaNaGrade >= 0) {
        irParaLinha(jaNaGrade);
        return;
      }
      const ok = await confirm({
        title: `Animal ${animal.brinco}`,
        description: `${animal.lotes?.nome ? `É do lote ${animal.lotes.nome}` : 'Está sem lote'} e não está nesta lista. Incluir nesta pesagem?`,
        confirmText: 'Incluir',
        cancelText: 'Não incluir',
      });
      if (!ok) {
        return;
      }
      const [nova] = await montarLinhas([animal]);
      if (nova) {
        setRows((prev) => [...prev, nova]);
        irParaLinha(rows.length);
      }
    } catch (err: any) {
      toast.error(
        `"${texto}" não está nesta lista, e não foi possível procurar no rebanho: ${err?.message || 'sem conexão'}.`
      );
    } finally {
      setBuscandoLeitura(false);
    }
  };

  const handleClearWeights = async () => {
    if (filledCount === 0) {
      return;
    }
    const confirmClear = await confirm({
      title: 'Atenção',
      description: '⚠️ Tem certeza que deseja limpar todos os novos pesos digitados nesta sessão?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!confirmClear) {
      return;
    }

    setRows(rows.map((r) => recalcRow({ ...r, newWeight: '' }, defaultDate)));
  };

  const handleCsvExport = () => {
    if (rows.length === 0) {
      toast('⚠️ Não há animais listados para exportação.', { icon: '⚠️' });
      return;
    }

    let csvContent =
      'ID do Animal;Brinco;Peso Anterior (kg);Novo Peso (kg);Data da Pesagem (AAAA-MM-DD)\n';
    rows.forEach((r) => {
      csvContent += `"${r.animal_id}";"${r.brinco}";"${r.lastWeight.toFixed(2)}";"";"${defaultDate}"\n`;
    });

    const blob = new Blob([new Uint8Array([0xef, 0xbb, 0xbf]), csvContent], {
      type: 'text/csv;charset=utf-8;',
    });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.setAttribute('href', url);
    link.setAttribute('download', `manejo_pesagem_${selectedLoteId ? 'lote' : 'geral'}.csv`);
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
  };

  const handleCsvImport = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) {
      return;
    }

    const reader = new FileReader();
    reader.onload = (event) => {
      try {
        const text = event.target?.result as string;
        if (!text) {
          return;
        }

        const lines = text.split('\n');
        const parsedMap: Record<string, { weight: string; date: string }> = {};

        for (let i = 1; i < lines.length; i++) {
          const line = lines[i].trim();
          if (!line) {
            continue;
          }

          let delimiter = ';';
          if (line.includes(',') && !line.includes(';')) {
            delimiter = ',';
          }

          const cols = line.split(delimiter);
          if (cols.length >= 4) {
            const animalId = cols[0].replace(/"/g, '').trim();
            const newWeight = cols[3].replace(/"/g, '').trim();
            const date = cols[4] ? cols[4].replace(/"/g, '').trim() : defaultDate;

            if (animalId && newWeight) {
              parsedMap[animalId] = { weight: newWeight, date };
            }
          }
        }

        // O salvamento usa UMA data (a do painel) para todas as linhas. Antes a coluna de
        // data da planilha era lida e ignorada em silêncio. Agora: data única na planilha
        // vira a data do painel; datas diferentes são avisadas (e a do painel prevalece).
        const normalizaData = (d: string): string | null => {
          const iso = /^(\d{4})-(\d{2})-(\d{2})$/.exec(d);
          if (iso) {
            return d;
          }
          const br = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(d);
          return br ? `${br[3]}-${br[2]}-${br[1]}` : null;
        };
        const datas = new Set<string>();
        let datasInvalidas = 0;
        Object.values(parsedMap).forEach((v) => {
          const n = normalizaData(v.date);
          if (n) {
            datas.add(n);
          } else {
            datasInvalidas++;
          }
        });
        let dataEfetiva = defaultDate;
        if (datas.size === 1 && datasInvalidas === 0) {
          dataEfetiva = [...datas][0];
          if (dataEfetiva !== defaultDate) {
            setDefaultDate(dataEfetiva);
          }
        }

        const newRows = rows.map((r) => {
          const match = parsedMap[r.animal_id];
          if (match) {
            return recalcRow({ ...r, newWeight: match.weight, origem: 'IMPORTACAO' }, dataEfetiva);
          }
          return r;
        });

        setRows(newRows);
        toast.success(
          `✅ Planilha carregada com sucesso! ${Object.keys(parsedMap).length} pesos carregados na grade para revisão.`
        );
        if (datas.size > 1 || datasInvalidas > 0) {
          toast(
            '⚠️ A planilha tem datas diferentes ou inválidas. A pesagem em lote grava uma única data (a do painel); separe a planilha por data se precisar de datas distintas.',
            { duration: 8000 }
          );
        }
      } catch (err: any) {
        toast.error(`❌ Erro ao ler planilha CSV: ${err.message}`);
      }
    };
    reader.readAsText(file);
    e.target.value = '';
  };

  // #8 — Smart save with confirmation for partial saves & business rules
  const ehCastravel = (r: WeightRow) =>
    String(r.sexo ?? '')
      .toUpperCase()
      .startsWith('M') && !r.castrado;

  /** Destino da linha: o escolhido à mão, senão o sugerido pela faixa do peso digitado ('' = fica). */
  const destinoDaLinha = (r: WeightRow): string =>
    r.destinoManual !== undefined
      ? r.destinoManual
      : (destinoPorFaixa(parsePeso(r.newWeight), faixas) ?? '');

  /** Confere a sessão antes de gravar; devolve a mensagem do primeiro problema. */
  const validarSessao = (pesados: WeightRow[]): string | null =>
    validarSessaoCurral({
      linhas: rows,
      pesados,
      faixas,
      sanitario,
      data: defaultDate,
      fazendaPadrao: activeFarm?.id ?? '',
    });

  /** Grava a sessão na ordem pesagens → sanitário → castração → desmama → remanejamentos. */
  const gravarSessao = async (payloads: Record<string, unknown>[], pesados: WeightRow[]) => {
    if (!sessaoIdRef.current) {
      sessaoIdRef.current = crypto.randomUUID();
    }
    guardarDigitado();
    const userId = await usuarioAtualId();
    const castrar = rows.filter((r) => r.castrar && ehCastravel(r));
    const desmamar = rows.filter((r) => r.desmamar);
    const idsDesmamaMovidos = new Set(loteDesmamaId ? desmamar.map((r) => r.animal_id) : []);
    const nomeLote = (id: string) => lots.find((l) => l.id === id)?.nome ?? id.slice(0, 8);
    const resultados = await executarSessaoCurral({
      tenantId: activeTenantId as string,
      sessaoId: sessaoIdRef.current,
      feitas: feitasRef.current,
      data: defaultDate,
      pesagens: payloads as never,
      brincos: Object.fromEntries(pesados.map((r) => [r.animal_id, r.brinco])),
      sanitario: sanitario.ativo
        ? montarItensSanitarios(
            sanitario,
            pesados.map((r) => ({ id: r.animal_id, fazenda_id: r.fazenda_id })),
            defaultDate,
            activeFarm?.id ?? ''
          )
        : [],
      castracao:
        castrar.length > 0
          ? { animalIds: castrar.map((r) => r.animal_id), metodo: metodoCastracao }
          : null,
      desmama:
        desmamar.length > 0
          ? {
              fazendaId: (desmamar[0].fazenda_id ?? activeFarm?.id) as string,
              itens: desmamar.map((r) => ({
                animal_id: r.animal_id,
                peso: parsePeso(r.newWeight) > 0 ? String(parsePeso(r.newWeight)) : null,
              })),
              loteDestinoId: loteDesmamaId || null,
            }
          : null,
      remanejamentos: agruparRemanejamentos(
        rows
          .filter((r) => !idsDesmamaMovidos.has(r.animal_id))
          .map((r) => ({
            animalId: r.animal_id,
            loteOrigemId: r.lote_id ?? null,
            loteDestinoId: destinoDaLinha(r) || null,
          }))
      ),
      userId,
      nomeLote,
      confirmarDesmama: (mensagem) =>
        confirm({
          title: 'Confirmar a desmama destes bezerros?',
          description: `Fora da idade usual (90 a 365 dias) ou já desmamados: ${mensagem}.`,
          confirmText: 'Confirmar',
          cancelText: 'Voltar',
        }),
    });
    const r = resumirOperacoes(resultados);
    onSaveSuccess();
    if (r.completo) {
      // eslint-disable-next-line require-atomic-updates -- a sessão só é zerada depois de gravar tudo
      sessaoIdRef.current = null;

      feitasRef.current = marcasDeOutrosAnimais(
        feitasRef.current,
        rows.map((x) => x.animal_id)
      );
      // Sai do rascunho o que foi gravado; o de outro lote continua guardado.
      guardarDigitado(
        rows.map((x) => ({
          ...x,
          newWeight: '',
          ecc: '',
          castrar: false,
          desmamar: false,
          destinoManual: undefined,
        }))
      );
      const soPesagens = r.operacoes.length === 1 && r.operacoes[0].chave === 'PESAGENS';
      if (soPesagens && r.operacoes[0].status === 'fila') {
        toast(
          concordar(
            `📵 Sem conexão: ${payloads.length} pesagem(ns) guardada(s) neste aparelho. Serão enviadas automaticamente quando o sinal voltar.`
          ),
          { duration: 9000 }
        );
      } else if (soPesagens) {
        toast.success(concordar(`${payloads.length} pesagem(ns) registrada(s).`));
      } else {
        toast.success(r.operacoes.map(textoOperacao).join('\n') || 'Sessão gravada.', {
          duration: 9000,
        });
      }
      onClose();
      return;
    }
    // Parte ficou pendente: mostra o resumo por operação e mantém o painel aberto.
    guardarDigitado();
    setResumo(r);
  };

  const handleSaveClick = async (e: React.FormEvent) => {
    e.preventDefault();

    const typedRows = rows.filter((r) => r.newWeight.trim() !== '' && parsePeso(r.newWeight) > 0);

    // Data no futuro (o banco também recusa)
    const hoje = todayLocalISO();
    if (defaultDate > hoje) {
      toast.error('❌ A data da pesagem não pode estar no futuro.');
      return;
    }

    // Peso fora da faixa da categoria: bloqueia (antes só gerava toast a cada tecla digitada)
    const foraDaFaixa = typedRows.filter((r) => r.outOfRange);
    if (foraDaFaixa.length > 0) {
      const lista = foraDaFaixa
        .slice(0, 5)
        .map((r) => {
          const l = limitesDePesagem(r.categoria, r.lastWeight);
          return `#${r.brinco} (${quantia(r.newWeight)} kg; esperado ${l.min}–${l.max})`;
        })
        .join(', ');
      toast.error(
        concordar(
          `❌ Peso fora da faixa da categoria em ${foraDaFaixa.length} animal(is): ${lista}${foraDaFaixa.length > 5 ? '…' : ''}. Corrija os valores destacados.`
        ),
        { duration: 7000 }
      );
      return;
    }

    // Data anterior à entrada do animal (o servidor também recusa): erro por linha.
    const comErroData = typedRows.filter((r) => r.dateError);
    if (comErroData.length > 0) {
      const lista = comErroData
        .slice(0, 5)
        .map((r) => `#${r.brinco} (${r.dateError})`)
        .join(', ');
      toast.error(
        concordar(
          `❌ Data da pesagem inválida em ${comErroData.length} animal(is): ${lista}${comErroData.length > 5 ? '…' : ''}. Ajuste a data padrão ou remova a pesagem desses animais.`
        ),
        { duration: 7000 }
      );
      return;
    }

    // Check Nutrition Warning (Safra)
    const loosingWeightCount = typedRows.filter((r) => r.gmd < 0).length;
    if (typedRows.length > 0 && loosingWeightCount / typedRows.length >= 0.3) {
      const confirmNutrition = await confirm({
        title: 'Atenção',
        description: `⚠️ ALERTA AGRONÔMICO: ${((loosingWeightCount / typedRows.length) * 100).toFixed(0)}% deste lote apresentou perda de peso. Recomenda-se avaliar o pasto ou suplementação. Deseja registrar as pesagens mesmo assim?`,
        confirmText: 'Confirmar',
        cancelText: 'Cancelar',
        variant: 'danger',
      });
      if (!confirmNutrition) {
        return;
      }
    }

    const pending = rows.length - filledCount;
    if (pending > 0 && filledCount > 0) {
      // Show inline summary instead of confirm dialog
      setShowSummary(true);
      return;
    }
    handleSubmit();
  };

  const handleSubmit = async () => {
    const rowsToInsert = rows.filter(
      (r) => r.newWeight.trim() !== '' && parsePeso(r.newWeight) > 0
    );

    if (rowsToInsert.length === 0) {
      toast('⚠️ Digite o peso de pelo menos 1 animal.', { icon: '⚠️' });
      return;
    }

    const erroSessao = validarSessao(rowsToInsert);
    if (erroSessao) {
      toast.error(`❌ ${erroSessao}`);
      return;
    }

    // Animais que JÁ têm pesagem nesta data: o índice único do banco derrubaria o lote
    // inteiro com um erro técnico. Avisa e oferece salvar só os demais.
    let toInsert = rowsToInsert;
    try {
      const jaPesados = new Set<string>();
      // Sem conexão a checagem é pulada (o servidor/fila reconcilia depois); com sinal ruim ela
      // não pode travar o curral: 4 s e segue.
      if (!semSinalAgora()) {
        await withTimeout(
          Promise.all(
            chunk(
              toInsert.map((r) => r.animal_id),
              200
            ).map(async (ids) => {
              const { data } = await supabase
                .from('pesagens')
                .select('animal_id')
                .eq('tenant_id', activeTenantId)
                .eq('data_pesagem', defaultDate)
                .is('deleted_at', null)
                .in('animal_id', ids);
              (data || []).forEach((d: any) => jaPesados.add(d.animal_id));
            })
          ),
          4000
        );
      }
      // Quem foi pesado NESTA sessão segue na lista: a pesagem dele é pulada, mas o manejo que ficou
      // pendente ainda precisa ir.
      const pesadoPorOutro = (r: WeightRow) =>
        jaPesados.has(r.animal_id) &&
        !pesagemJaEntrou(feitasRef.current, {
          animal_id: r.animal_id,
          data_pesagem: defaultDate,
          peso: parsePeso(r.newWeight),
        } as never);
      const duplicados = toInsert.filter(pesadoPorOutro);
      if (duplicados.length > 0) {
        const dataTxt = parseLocalDate(defaultDate)?.toLocaleDateString('pt-BR') ?? defaultDate;
        const lista =
          duplicados
            .slice(0, 8)
            .map((r) => `#${r.brinco}`)
            .join(', ') + (duplicados.length > 8 ? `… (+${duplicados.length - 8})` : '');
        const restantes = toInsert.length - duplicados.length;
        const okDup = await confirm({
          title: 'Animais já pesados nesta data',
          description:
            restantes > 0
              ? concordar(
                  `${duplicados.length} animal(is) já têm pesagem em ${dataTxt}: ${lista}. Salvar apenas os outros ${restantes}? (As pesagens existentes não serão alteradas.)`
                )
              : `Todos os ${duplicados.length} animais digitados já têm pesagem em ${dataTxt}: ${lista}. Edite as pesagens existentes ou escolha outra data.`,
          confirmText: restantes > 0 ? 'Salvar os demais' : 'Entendi',
          cancelText: 'Cancelar',
          variant: 'danger',
        });
        if (!okDup || restantes === 0) {
          return;
        }
        toInsert = toInsert.filter((r) => !pesadoPorOutro(r));
      }
    } catch {
      /* a checagem não bloqueia o salvamento: o índice único do banco continua protegendo */
    }

    const hasWarnings = toInsert.some((r) => r.isTypoWarning);
    if (hasWarnings) {
      const nAviso = toInsert.filter((r) => r.isTypoWarning).length;
      const confirmSave = await confirm({
        title: 'Atenção',
        description: concordar(
          `⚠️ ${nAviso} animal(is) com variação de peso acima de 30% em relação à última pesagem ou GMD improvável (acima de ${GMD_MAX_PLAUSIVEL} kg/dia). Deseja salvar as pesagens mesmo assim?`
        ),
        confirmText: 'Confirmar',
        cancelText: 'Cancelar',
        variant: 'danger',
      });
      if (!confirmSave) {
        return;
      }
    }

    setIsSubmitting(true);
    setShowSummary(false);
    try {
      const payloads = toInsert.map((r) => ({
        tenant_id: activeTenantId,
        // Fazenda do animal: em "Visão Global" a fazenda ativa não é a dele, e a pesagem ficava
        // invisível ao filtrar por fazenda (e fora do GMD por fazenda).
        fazenda_id: r.fazenda_id ?? activeFarm?.id ?? null,
        animal_id: r.animal_id,
        peso: parsePeso(r.newWeight),
        data_pesagem: defaultDate,
        observacao: defaultObservation || null,
        tipo: r.desmamar ? 'DESMAMA' : tipoPesagem,
        em_jejum: emJejumSessao,
        origem: r.origem ?? 'MANUAL',
        ...(eccValido(r.ecc) ? { ecc: Number(r.ecc) } : {}),
      }));

      // Sem sinal (ou envio travado) a pesagem fica guardada neste aparelho e vai sozinha quando a
      // conexão voltar; se o servidor RECUSAR, o resumo por operação mostra o motivo.
      await gravarSessao(payloads, toInsert);
    } catch (err: any) {
      const msg: string = err?.message || 'erro desconhecido';
      const friendly =
        err?.code === '23505' || /ux_pesagens_tenant_animal_data|duplicate key/i.test(msg)
          ? 'algum animal já tem pesagem nesta data (a lista mudou durante o preenchimento). Reabra o painel e confira.'
          : msg;
      toast.error(`❌ Erro ao salvar pesagens em lote: ${friendly}`);
    } finally {
      setIsSubmitting(false);
    }
  };

  if (!isOpen) {
    return null;
  }

  // Linha digitada mas que NÃO pode ser salva (peso fora da faixa ou data anterior à entrada):
  // não conta como "pesada", não entra nas médias e o clique em Salvar explica o motivo.
  const rowBloqueada = (r: WeightRow) => r.outOfRange || !!r.dateError;
  const filledCount = rows.filter((r) => {
    const v = parsePeso(r.newWeight);
    return !isNaN(v) && v > 0 && !rowBloqueada(r);
  }).length;
  const hasBlockedRows = rows.some(
    (r) => r.newWeight.trim() !== '' && parsePeso(r.newWeight) > 0 && rowBloqueada(r)
  );
  const pendingCount = rows.length - filledCount;
  const progressPct = rows.length > 0 ? (filledCount / rows.length) * 100 : 0;

  const typedRows = rows.filter(
    (r) => r.newWeight.trim() !== '' && parsePeso(r.newWeight) > 0 && !rowBloqueada(r)
  );
  const avgNewWeight =
    typedRows.length > 0
      ? typedRows.reduce((sum, r) => sum + parsePeso(r.newWeight), 0) / typedRows.length
      : 0;
  // GMD médio só entre animais que TÊM GMD (antes os sem GMD entravam como 0 e puxavam a média)
  const rowsComGmd = typedRows.filter((r) => r.hasGmd);
  const avgGmd =
    rowsComGmd.length > 0 ? rowsComGmd.reduce((sum, r) => sum + r.gmd, 0) / rowsComGmd.length : 0;
  const totalGain = typedRows.reduce((sum, r) => sum + r.evolucao, 0);
  const warningCount = typedRows.filter((r) => r.isTypoWarning).length;
  const abateCount = typedRows.filter((r) => r.isAbate).length;
  const totalCastrar = rows.filter((r) => r.castrar && ehCastravel(r)).length;
  const totalDesmamar = rows.filter((r) => r.desmamar).length;
  const patchRow = (id: string, patch: Partial<WeightRow>) =>
    setRows((prev) => prev.map((r) => (r.animal_id === id ? { ...r, ...patch } : r)));

  // #1 â€” progress bar color
  const progressColor =
    progressPct === 100 ? '#10b981' : progressPct >= 50 ? 'hsl(var(--brand))' : 'hsl(38 92% 50%)';

  return (
    <SidePanel
      // Enter em qualquer campo não envia o formulário (recarregaria a página).
      onSubmit={(e) => e.preventDefault()}
      isOpen={isOpen}
      onClose={onClose}
      dirty={quantasDigitadas(rows) > 0}
      title="Lançamento Rápido em Massa (Modo Curral)"
      subtitle="Selecione o lote ou todos os animais para inserir pesos em série usando navegação por teclado."
      icon={Scale}
      size="xxlarge"
      hideSubmit={true}
      contentPadding={0}
      customFooter={
        <div
          style={{
            padding: '0px',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            width: '100%',
          }}
        >
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '12px',
              flexWrap: 'nowrap',
              overflow: 'hidden',
            }}
          >
            {rows.length > 0 && (
              <div
                style={{ display: 'flex', alignItems: 'center', gap: '8px', marginRight: '4px' }}
              >
                <span
                  style={{
                    fontSize: '11px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    whiteSpace: 'nowrap',
                  }}
                >
                  Progresso:
                </span>
                <span
                  style={{
                    fontSize: '11.5px',
                    fontWeight: 900,
                    color: progressColor,
                    whiteSpace: 'nowrap',
                  }}
                >
                  {filledCount}/{rows.length}
                </span>
                <div
                  style={{
                    width: '80px',
                    height: '6px',
                    background: 'hsl(var(--bg-main))',
                    borderRadius: '3px',
                    overflow: 'hidden',
                    display: 'inline-block',
                  }}
                >
                  <div
                    style={{
                      height: '100%',
                      width: `${progressPct}%`,
                      background:
                        progressPct === 100
                          ? 'linear-gradient(90deg, #10b981, #059669)'
                          : progressPct >= 50
                            ? 'linear-gradient(90deg, hsl(var(--brand)), hsl(var(--brand) / 0.8))'
                            : 'linear-gradient(90deg, hsl(38 92% 50%), hsl(38 92% 65%))',
                      borderRadius: '3px',
                      transition: 'width 0.4s cubic-bezier(0.4, 0, 0.2, 1)',
                    }}
                  />
                </div>
                <span
                  style={{
                    fontSize: '11.5px',
                    fontWeight: 900,
                    color: progressColor,
                    whiteSpace: 'nowrap',
                  }}
                >
                  {progressPct.toFixed(0)}%
                </span>
                {warningCount > 0 && (
                  <span
                    style={{
                      fontSize: '9.5px',
                      fontWeight: 800,
                      color: 'hsl(38 92% 50%)',
                      background: 'hsl(38 92% 50% / 0.1)',
                      padding: '1px 5px',
                      borderRadius: '6px',
                      border: '1px solid hsl(38 92% 50% / 0.2)',
                      whiteSpace: 'nowrap',
                    }}
                  >
                    ⚠️ {warningCount}
                  </span>
                )}
                {abateCount > 0 && (
                  <span
                    style={{
                      fontSize: '9.5px',
                      fontWeight: 800,
                      color: '#10b981',
                      background: 'hsl(142 71% 45% / 0.1)',
                      padding: '1px 5px',
                      borderRadius: '6px',
                      border: '1px solid hsl(142 71% 45% / 0.2)',
                      whiteSpace: 'nowrap',
                    }}
                  >
                    🏆 {abateCount}
                  </span>
                )}
                <span
                  style={{
                    width: '1.5px',
                    height: '12px',
                    background: 'hsl(var(--border) / 0.6)',
                    marginLeft: '4px',
                  }}
                />
              </div>
            )}

            {filledCount > 0 ? (
              <>
                <span
                  style={{
                    fontSize: '11.5px',
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                    whiteSpace: 'nowrap',
                  }}
                >
                  Média:{' '}
                  <strong style={{ color: 'hsl(var(--text-main))' }}>
                    {avgNewWeight.toFixed(1).replace('.', ',')} kg
                  </strong>
                </span>
                <span
                  style={{
                    width: '1.5px',
                    height: '12px',
                    background: 'hsl(var(--border) / 0.6)',
                    flexShrink: 0,
                  }}
                />
                <span
                  style={{
                    fontSize: '11.5px',
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                    whiteSpace: 'nowrap',
                  }}
                >
                  GMD:{' '}
                  <strong style={{ color: avgGmd >= 0 ? '#10b981' : '#ef4444' }}>
                    {avgGmd.toFixed(2).replace('.', ',')} kg/dia
                  </strong>
                </span>
                <span
                  style={{
                    width: '1.5px',
                    height: '12px',
                    background: 'hsl(var(--border) / 0.6)',
                    flexShrink: 0,
                  }}
                />
                <span
                  style={{
                    fontSize: '11.5px',
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                    whiteSpace: 'nowrap',
                  }}
                >
                  Ganho total:{' '}
                  <strong style={{ color: totalGain >= 0 ? '#10b981' : '#ef4444' }}>
                    {totalGain >= 0
                      ? `+${totalGain.toFixed(1).replace('.', ',')}`
                      : totalGain.toFixed(1).replace('.', ',').replace('.', ',')}{' '}
                    kg
                  </strong>
                </span>
              </>
            ) : (
              <span
                style={{
                  fontSize: '11.5px',
                  color: 'hsl(var(--text-muted) / 0.5)',
                  fontWeight: 600,
                }}
              >
                Preencha os pesos para ver as estatísticas
              </span>
            )}
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
            <button
              type="button"
              {...{ [ATRIBUTO_SAIR]: '' }}
              className="glass-btn secondary"
              style={{
                padding: '10px 20px',
                borderRadius: '12px',
                fontSize: '13px',
                fontWeight: 700,
                cursor: 'pointer',
              }}
            >
              Cancelar
            </button>
            <button
              type="button"
              onClick={handleSaveClick}
              disabled={isSubmitting || (filledCount === 0 && !hasBlockedRows)}
              className="primary-btn"
              style={{
                padding: '10px 24px',
                borderRadius: '12px',
                fontSize: '13px',
                fontWeight: 900,
                cursor:
                  isSubmitting || (filledCount === 0 && !hasBlockedRows)
                    ? 'not-allowed'
                    : 'pointer',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                opacity: filledCount === 0 ? 0.5 : 1,
                background:
                  pendingCount > 0 && filledCount > 0
                    ? 'linear-gradient(135deg, hsl(38 92% 45%), hsl(38 92% 55%))'
                    : undefined,
                boxShadow: filledCount > 0 ? '0 4px 14px hsl(var(--brand) / 0.3)' : 'none',
              }}
            >
              {isSubmitting ? (
                <>
                  <Loader2 size={16} className="spin" /> Salvando...
                </>
              ) : pendingCount > 0 && filledCount > 0 ? (
                <>
                  <AlertTriangle size={16} /> Salvar {filledCount} de {rows.length}
                </>
              ) : (
                <>
                  <CheckCircle2 size={16} /> Salvar {quantos(filledCount, 'pesagem', 'pesagens')}
                </>
              )}
            </button>
          </div>
        </div>
      }
    >
      <div style={{ display: 'flex', flexDirection: 'column', height: '100%', width: '100%' }}>
        {/* ── Indicador de balança conectada ── */}
        {scaleState.status === 'CONNECTED' && (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 8,
              padding: '7px 20px',
              background: 'hsl(142 76% 36% / 0.08)',
              borderBottom: '1px solid hsl(142 76% 36% / 0.2)',
            }}
          >
            <div
              style={{
                width: 7,
                height: 7,
                borderRadius: '50%',
                background: 'hsl(142 76% 45%)',
                boxShadow: '0 0 6px hsl(142 76% 45%)',
                flexShrink: 0,
              }}
            />
            <span
              style={{
                fontSize: 11,
                fontWeight: 700,
                color: 'hsl(142 76% 45%)',
                letterSpacing: '0.04em',
              }}
            >
              BALANÇA {scaleState.brand} CONECTADA — {scaleState.deviceName}
            </span>
            {scaleState.currentWeight !== null && (
              <span
                style={{
                  marginLeft: 'auto',
                  fontSize: 12,
                  fontWeight: 900,
                  color: 'hsl(142 76% 45%)',
                }}
              >
                ⚡ {scaleState.currentWeight.toFixed(1).replace('.', ',')} kg
              </span>
            )}
          </div>
        )}
        {/* ── Filters Row ── */}
        <div
          style={{
            padding: '20px',
            background: 'hsl(var(--bg-main) / 0.2)',
            borderBottom: '1px solid hsl(var(--border) / 0.4)',
            display: 'grid',
            gridTemplateColumns: 'repeat(4, 1fr)',
            gap: '20px',
            alignItems: 'flex-end',
          }}
        >
          <div>
            <label
              style={{
                display: 'block',
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                marginBottom: '8px',
              }}
            >
              <Layers size={11} style={{ marginRight: '4px' }} /> Filtrar Origem
              {rows.length > 0 && (
                <span
                  style={{
                    marginLeft: '6px',
                    fontSize: '10px',
                    fontWeight: 700,
                    color: 'hsl(var(--brand))',
                    background: 'hsl(var(--brand) / 0.1)',
                    padding: '1px 6px',
                    borderRadius: '8px',
                  }}
                >
                  {quantos(rows.length, 'animal', 'animais')}
                </span>
              )}
            </label>
            <div style={{ position: 'relative' }}>
              <SearchableSelect
                value={selectedLoteId}
                onChange={handleLoteChange}
                disabled={loadingLots}
                placeholder="Todos os Animais Ativos"
                options={[
                  { value: '', label: 'Todos os Animais Ativos' },
                  ...lots.map((l) => ({ value: l.id, label: `Lote: ${l.nome}` })),
                ]}
              />
            </div>
          </div>

          <div>
            <label
              style={{
                display: 'block',
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                marginBottom: '8px',
              }}
            >
              <TrendingUp size={11} style={{ marginRight: '4px' }} /> Método de Lançamento
            </label>
            <div style={{ position: 'relative' }}>
              <select
                value={activeTab}
                onChange={(e) => setActiveTab(e.target.value as any)}
                style={{
                  width: '100%',
                  padding: '10px 14px',
                  background: 'hsl(var(--bg-card))',
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '12px',
                  color: 'hsl(var(--text-main))',
                  fontSize: '13px',
                  fontWeight: 700,
                  appearance: 'none',
                  cursor: 'pointer',
                }}
              >
                <option value="manual">⌨️ Digitação Manual (Teclado)</option>
                <option value="planilha">📊 Planilha de Manejo (CSV)</option>
                <option value="smart">🔌 Curral Smart (Balança / RFID)</option>
              </select>
              <ChevronDown
                size={14}
                style={{
                  position: 'absolute',
                  right: '14px',
                  top: '50%',
                  transform: 'translateY(-50%)',
                  color: 'hsl(var(--text-muted))',
                  pointerEvents: 'none',
                }}
              />
            </div>
          </div>

          <div>
            <label
              style={{
                display: 'block',
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                marginBottom: '8px',
              }}
            >
              <Calendar size={11} style={{ marginRight: '4px' }} /> Data da Pesagem Padrão
            </label>
            <DateInput
              type="date"
              value={defaultDate}
              onChange={(e) => setDefaultDate(e.target.value)}
              style={{
                width: '100%',
                padding: '9px 14px',
                background: 'hsl(var(--bg-card))',
                border: '1px solid hsl(var(--border))',
                borderRadius: '12px',
                color: 'hsl(var(--text-main))',
                fontSize: '13px',
                fontWeight: 700,
              }}
            />
          </div>

          <div>
            <label
              style={{
                display: 'block',
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                marginBottom: '8px',
              }}
            >
              Observação Padrão (Opcional)
            </label>
            <input
              type="text"
              placeholder="Ex: Pesagem geral, vacinação de aftosa..."
              value={defaultObservation}
              onChange={(e) => setDefaultObservation(e.target.value)}
              style={{
                width: '100%',
                padding: '9px 14px',
                background: 'hsl(var(--bg-card))',
                border: '1px solid hsl(var(--border))',
                borderRadius: '12px',
                color: 'hsl(var(--text-main))',
                fontSize: '13px',
                fontWeight: 600,
              }}
            />
          </div>
        </div>

        {/* ── REB-34: condição da pesagem (vale para toda a sessão) ── */}
        <div
          style={{
            padding: '10px 20px',
            display: 'flex',
            alignItems: 'center',
            gap: '16px',
            flexWrap: 'wrap',
            borderBottom: '1px solid hsl(var(--border) / 0.4)',
          }}
        >
          <label
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '8px',
              fontSize: '11px',
              fontWeight: 800,
              color: 'hsl(var(--text-muted))',
            }}
          >
            Tipo da pesagem
            <select
              aria-label="Tipo da pesagem"
              value={tipoPesagem}
              disabled={isSubmitting}
              onChange={(e) => setTipoPesagem(e.target.value as TipoPesagem)}
              style={{
                padding: '6px 10px',
                borderRadius: '8px',
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-card))',
                color: 'hsl(var(--text-main))',
                fontSize: '12px',
                fontWeight: 700,
              }}
            >
              {TIPOS_PESAGEM.map((t) => (
                <option key={t.value} value={t.value}>
                  {t.label}
                </option>
              ))}
            </select>
          </label>
          <label
            title={`Peso em jejum ≈ peso cheio menos ${quebraJejumPct}% (quebra configurável em Configurações > Rebanho).`}
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '6px',
              fontSize: '12px',
              fontWeight: 700,
              color: 'hsl(var(--text-main))',
            }}
          >
            <input
              type="checkbox"
              checked={emJejumSessao}
              disabled={isSubmitting}
              onChange={(e) => setEmJejumSessao(e.target.checked)}
            />
            Em jejum (todos desta sessão)
          </label>
        </div>

        <SessaoCurralPanel
          tenantId={activeTenantId as string}
          lotes={lots}
          faixas={faixas}
          onFaixas={setFaixas}
          sanitario={sanitario}
          onSanitario={setSanitario}
          metodoCastracao={metodoCastracao}
          onMetodoCastracao={setMetodoCastracao}
          loteDesmamaId={loteDesmamaId}
          onLoteDesmama={setLoteDesmamaId}
          totalCastrar={totalCastrar}
          totalDesmamar={totalDesmamar}
          disabled={isSubmitting}
        />

        {resumo && (
          <div
            role="status"
            style={{
              padding: '12px 20px',
              background: resumo.completo ? 'hsl(142 71% 45% / 0.08)' : 'hsl(38 92% 50% / 0.1)',
              borderBottom: '1px solid hsl(var(--border) / 0.4)',
            }}
          >
            <div style={{ fontSize: '12px', fontWeight: 900, marginBottom: '6px' }}>
              Resumo da passada: {resumo.entrou} entrou
              {resumo.pendentes > 0 ? `, ${resumo.pendentes} ficou pendente` : ''}
            </div>
            <ul style={{ margin: 0, paddingLeft: '18px', fontSize: '12px', lineHeight: 1.5 }}>
              {resumo.operacoes.map((o) => (
                <li key={o.chave}>{textoOperacao(o)}</li>
              ))}
            </ul>
            <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}>
              O que já entrou não é repetido ao salvar de novo (pesagens do dia são conferidas e a
              apartação usa a mesma chave). Corrija o que ficou pendente e salve outra vez, ou
              feche.
            </div>
            <button
              type="button"
              onClick={() => setResumo(null)}
              className="glass-btn secondary"
              style={{
                marginTop: '8px',
                padding: '6px 12px',
                borderRadius: '8px',
                fontSize: '11px',
                fontWeight: 800,
              }}
            >
              Dispensar resumo
            </button>
          </div>
        )}

        {/* Smart Corral Bar */}
        {activeTab === 'smart' && (
          <div
            style={{
              padding: '12px 20px',
              background: 'hsl(var(--bg-main) / 0.3)',
              borderBottom: '1px solid hsl(var(--border) / 0.4)',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              flexWrap: 'wrap',
              gap: '15px',
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
              {scaleState.status === 'CONNECTED' ? (
                <div
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: 6,
                    padding: '4px 10px',
                    background: 'hsl(142 76% 36% / 0.1)',
                    border: '1px solid hsl(142 76% 36% / 0.3)',
                    borderRadius: 8,
                  }}
                >
                  <div
                    style={{
                      width: 6,
                      height: 6,
                      borderRadius: '50%',
                      background: 'hsl(142 76% 45%)',
                      boxShadow: '0 0 5px hsl(142 76% 45%)',
                    }}
                  />
                  <span style={{ fontSize: 11, fontWeight: 700, color: 'hsl(142 76% 45%)' }}>
                    {scaleState.brand} ATIVA — aguardando pesagem...
                  </span>
                </div>
              ) : (
                <span style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                  Balança não conectada — use Configurar Balança
                </span>
              )}
            </div>
            <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
              <span
                style={{
                  fontSize: '11px',
                  fontWeight: 800,
                  color: 'hsl(var(--text-muted))',
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: '4px',
                }}
              >
                <Award size={12} /> Bastão ou brinco:
              </span>
              <input
                type="text"
                placeholder={
                  buscandoLeitura ? 'Procurando…' : 'Leia o chip ou digite o brinco e Enter'
                }
                aria-label="Leitura do bastão ou brinco"
                disabled={buscandoLeitura}
                id="leitura-bastao"
                value={rfidSearch}
                onChange={(e) => setRfidSearch(e.target.value)}
                // Sem <form> próprio: dentro do painel (que já é um form) o Enter do leitor
                // recarregava a página e perdia os pesos digitados.
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    handleRfidScan();
                  }
                }}
                style={{
                  padding: '6px 12px',
                  borderRadius: '8px',
                  fontSize: '11px',
                  fontWeight: 700,
                  width: '260px',
                  background: 'hsl(var(--bg-card))',
                  border: '1px solid hsl(var(--border))',
                  color: 'hsl(var(--text-main))',
                  outline: 'none',
                }}
              />
            </div>
          </div>
        )}

        {/* Planilha Bar */}
        {activeTab === 'planilha' && (
          <div
            style={{
              padding: '12px 20px',
              background: 'hsl(var(--bg-main) / 0.4)',
              borderBottom: '1px solid hsl(var(--border) / 0.4)',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              flexWrap: 'nowrap',
              gap: '20px',
            }}
          >
            <span
              style={{
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                whiteSpace: 'nowrap',
              }}
            >
              Manejo por Planilha: exporte para Excel, preencha e reimporte!
            </span>
            <div style={{ display: 'flex', alignItems: 'center', gap: '10px', flexShrink: 0 }}>
              {filledCount > 0 && (
                <button
                  type="button"
                  onClick={handleClearWeights}
                  className="glass-btn secondary"
                  style={{
                    padding: '8px 14px',
                    borderRadius: '10px',
                    fontSize: '12px',
                    fontWeight: 800,
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: '6px',
                    cursor: 'pointer',
                    borderColor: 'hsl(340 70% 50% / 0.3)',
                    background: 'hsl(340 70% 50% / 0.05)',
                    color: 'hsl(340 70% 50%)',
                    transition: 'all 0.2s',
                  }}
                >
                  Limpar Lançamentos
                </button>
              )}
              <button
                type="button"
                onClick={handleCsvExport}
                className="glass-btn secondary"
                style={{
                  padding: '8px 14px',
                  borderRadius: '10px',
                  fontSize: '12px',
                  fontWeight: 800,
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: '6px',
                  cursor: 'pointer',
                }}
              >
                <Download size={14} /> Exportar Modelo (CSV)
              </button>
              <button
                type="button"
                onClick={() => document.getElementById('batch-csv-upload')?.click()}
                className="glass-btn secondary"
                style={{
                  padding: '8px 14px',
                  borderRadius: '10px',
                  fontSize: '12px',
                  fontWeight: 800,
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: '6px',
                  cursor: 'pointer',
                  borderColor: 'hsl(var(--brand) / 0.4)',
                  background: 'hsl(var(--brand) / 0.08)',
                  color: 'hsl(var(--brand))',
                }}
              >
                <Upload size={14} /> Importar Planilha (CSV)
              </button>
              <input
                type="file"
                id="batch-csv-upload"
                accept=".csv"
                style={{ display: 'none' }}
                onChange={handleCsvImport}
              />
            </div>
          </div>
        )}

        {/* #3 â€” keyboard hint bar */}
        {activeTab === 'manual' && rows.length > 0 && !loadingAnimals && (
          <div
            style={{
              padding: '6px 20px',
              background: 'hsl(var(--brand) / 0.04)',
              borderBottom: '1px solid hsl(var(--border) / 0.3)',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'flex-end',
              gap: '16px',
            }}
          >
            <span
              style={{
                fontSize: '10px',
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                display: 'flex',
                alignItems: 'center',
                gap: '4px',
              }}
            >
              <ArrowDown size={10} />
              <span
                style={{
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '3px',
                  padding: '0px 4px',
                  fontFamily: 'monospace',
                  fontSize: '10px',
                }}
              >
                Enter
              </span>
              ou
              <span
                style={{
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '3px',
                  padding: '0px 4px',
                  fontFamily: 'monospace',
                  fontSize: '10px',
                }}
              >
                ↓
              </span>
              avança para o próximo animal
            </span>
            <span
              style={{
                fontSize: '10px',
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                display: 'flex',
                alignItems: 'center',
                gap: '4px',
              }}
            >
              <span
                style={{
                  background: 'hsl(var(--bg-main))',
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '3px',
                  padding: '0px 4px',
                  fontFamily: 'monospace',
                  fontSize: '10px',
                }}
              >
                ↑
              </span>
              volta ao anterior
            </span>
          </div>
        )}

        {/* â”€â”€ Animals Grid â”€â”€ */}
        <div style={{ flex: 1, overflowY: 'auto', padding: '0', minHeight: '300px' }}>
          {loadingAnimals ? (
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                justifyContent: 'center',
                height: '240px',
                gap: '12px',
              }}
            >
              <Loader2 size={32} className="spin" color="hsl(var(--brand))" />
              <span style={{ fontSize: '13px', color: 'hsl(var(--text-muted))', fontWeight: 700 }}>
                Buscando animais da fazenda...
              </span>
            </div>
          ) : rows.length === 0 ? (
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                justifyContent: 'center',
                height: '240px',
                color: 'hsl(var(--text-muted))',
                gap: '8px',
              }}
            >
              <Scale size={36} style={{ opacity: 0.4 }} />
              <span style={{ fontSize: '13px', fontWeight: 700 }}>
                Nenhum animal ativo encontrado nesta seleção.
              </span>
            </div>
          ) : (
            <table className="tabela-quadro">
              <thead style={{ position: 'sticky', top: 0, zIndex: 2 }}>
                <tr
                  style={{
                    background: 'hsl(var(--bg-card))',
                    borderBottom: '2px solid hsl(var(--border))',
                  }}
                >
                  <th
                    style={{
                      padding: '10px 16px',
                      fontSize: '11px',
                      fontWeight: 900,
                      color: 'hsl(var(--text-muted))',
                      width: '260px',
                    }}
                  >
                    Animal / Brinco
                  </th>
                  <th
                    style={{
                      padding: '10px 16px',
                      fontSize: '11px',
                      fontWeight: 900,
                      color: 'hsl(var(--text-muted))',
                      textAlign: 'center',
                    }}
                  >
                    Peso Anterior (kg)
                  </th>
                  <th
                    style={{
                      padding: '10px 16px',
                      fontSize: '11px',
                      fontWeight: 900,
                      color: 'hsl(var(--text-muted))',
                      textAlign: 'center',
                      width: '160px',
                    }}
                  >
                    Novo Peso (kg | @)
                  </th>
                  <th
                    style={{
                      padding: '10px 16px',
                      fontSize: '11px',
                      fontWeight: 900,
                      color: 'hsl(var(--text-muted))',
                      textAlign: 'center',
                    }}
                  >
                    Evolução (kg)
                  </th>
                  <th
                    style={{
                      padding: '10px 16px',
                      fontSize: '11px',
                      fontWeight: 900,
                      color: 'hsl(var(--text-muted))',
                      textAlign: 'center',
                    }}
                  >
                    GMD Projetado
                  </th>
                  <th
                    style={{
                      padding: '10px 16px',
                      fontSize: '11px',
                      fontWeight: 900,
                      color: 'hsl(var(--text-muted))',
                      textAlign: 'center',
                      width: '200px',
                    }}
                  >
                    Status / Predição
                  </th>
                  <th style={thCurral}>ECC (1–5)</th>
                  <th style={thCurral}>Apartar para</th>
                  <th style={thCurral}>Castrar</th>
                  <th style={thCurral}>Desmamar</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((row, index) => {
                  const newW = parsePeso(row.newWeight);
                  const { isAbate } = row;
                  const isPesado = row.newWeight !== '' && !isNaN(newW);
                  const isFocused = focusedIndex === index;

                  let rowBg = 'transparent';
                  let rowBorder = '1px solid hsl(var(--border) / 0.4)';
                  if (isFocused) {
                    rowBg = 'hsl(var(--brand) / 0.04)';
                    rowBorder = '1px solid hsl(var(--brand) / 0.15)';
                  } else if (row.outOfRange) {
                    rowBg = 'hsl(0 84% 60% / 0.06)';
                  } else if (row.isTypoWarning) {
                    rowBg = 'hsl(38 92% 50% / 0.04)';
                  } else if (isPesado) {
                    rowBg = 'hsl(142 71% 45% / 0.03)';
                  }

                  return (
                    <tr
                      key={row.animal_id}
                      style={{
                        borderBottom: rowBorder,
                        background: rowBg,
                        transition: 'all 0.15s',
                      }}
                    >
                      <td
                        style={{
                          padding: '12px 16px',
                          fontWeight: 800,
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                          <span
                            style={{
                              width: '8px',
                              height: '8px',
                              borderRadius: '50%',
                              flexShrink: 0,
                              background: isFocused
                                ? 'hsl(var(--brand))'
                                : row.isTypoWarning
                                  ? 'hsl(38 92% 50%)'
                                  : isPesado
                                    ? '#10b981'
                                    : 'hsl(var(--border))',
                              boxShadow: isFocused
                                ? '0 0 6px hsl(var(--brand) / 0.5)'
                                : isPesado && !row.isTypoWarning
                                  ? '0 0 4px hsl(142 71% 45% / 0.4)'
                                  : 'none',
                              transition: 'all 0.2s',
                            }}
                          />
                          <span
                            style={{
                              fontSize: '12px',
                              background: 'hsl(var(--brand) / 0.1)',
                              color: 'hsl(var(--brand))',
                              padding: '4px 10px',
                              borderRadius: '8px',
                              fontWeight: 800,
                            }}
                          >
                            #{row.brinco}
                          </span>
                          <button
                            type="button"
                            title="Trocar brinco (perdeu ou estragou)"
                            aria-label={`Trocar brinco do animal ${row.brinco}`}
                            onClick={() => setBrincoTroca(row)}
                            style={{
                              background: 'none',
                              border: 'none',
                              cursor: 'pointer',
                              fontSize: '10px',
                              fontWeight: 800,
                              color: 'hsl(var(--text-muted))',
                              textDecoration: 'underline',
                              padding: 0,
                            }}
                          >
                            trocar
                          </button>
                          {isPesado && (
                            <CheckCircle2
                              size={14}
                              style={{
                                color: row.isTypoWarning ? 'hsl(38 92% 50%)' : '#10b981',
                                flexShrink: 0,
                              }}
                            />
                          )}
                        </div>
                      </td>

                      <td
                        style={{
                          padding: '12px 16px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-muted))',
                          textAlign: 'center',
                        }}
                      >
                        {row.lastWeight
                          ? `${row.lastWeight.toFixed(2).replace('.', ',')} kg`
                          : 'N/A'}
                        {row.lastDate && (
                          <div
                            style={{
                              fontSize: '10px',
                              fontWeight: 600,
                              color: 'hsl(var(--text-muted) / 0.6)',
                              marginTop: '2px',
                            }}
                          >
                            {parseLocalDate(row.lastDate)?.toLocaleDateString('pt-BR') ?? '--'}
                          </div>
                        )}
                      </td>

                      <td style={{ padding: '12px 16px', textAlign: 'center' }}>
                        <div
                          style={{
                            display: 'flex',
                            flexDirection: 'column',
                            alignItems: 'center',
                            gap: '4px',
                          }}
                        >
                          <div style={{ position: 'relative', width: '100%' }}>
                            <CampoNumero
                              casas={1}
                              className="no-spin"
                              id={`weight-input-${index}`}
                              placeholder="0,00"
                              value={row.newWeight}
                              onChange={(e) => handleWeightChange(index, e.target.value)}
                              onKeyDown={(e) => handleKeyDown(e, index)}
                              onFocus={() => {
                                setActiveFocusedIndex(index);
                                setFocusedIndex(index);
                              }}
                              onBlur={() => setFocusedIndex(null)}
                              disabled={isSubmitting}
                              style={{
                                width: '100%',
                                padding: '8px 45px 8px 12px',
                                background: isFocused
                                  ? 'hsl(var(--brand) / 0.05)'
                                  : 'hsl(var(--bg-card))',
                                border: row.outOfRange
                                  ? '1.5px solid #ef4444'
                                  : row.isTypoWarning
                                    ? '1.5px solid hsl(38 92% 50%)'
                                    : isFocused
                                      ? '1.5px solid hsl(var(--brand))'
                                      : isPesado
                                        ? '1.5px solid hsl(142 71% 45% / 0.4)'
                                        : '1px solid hsl(var(--border))',
                                borderRadius: '8px',
                                color: 'hsl(var(--text-main))',
                                fontSize: '14px',
                                fontWeight: 800,
                                textAlign: 'center',
                                outline: 'none',
                                boxShadow: row.outOfRange
                                  ? '0 0 0 3px rgba(239, 68, 68, 0.15)'
                                  : row.isTypoWarning
                                    ? '0 0 0 3px hsl(38 92% 50% / 0.15)'
                                    : isFocused
                                      ? '0 0 0 3px hsl(var(--brand) / 0.12)'
                                      : 'none',
                                transition: 'all 0.15s',
                              }}
                            />
                            {row.arrobas > 0 && !row.isTimeTravelWarning && (
                              <div
                                style={{
                                  position: 'absolute',
                                  right: '6px',
                                  top: '50%',
                                  transform: 'translateY(-50%)',
                                  fontSize: '10px',
                                  fontWeight: 800,
                                  color: 'hsl(var(--brand))',
                                  background: 'hsl(var(--brand) / 0.1)',
                                  padding: '3px 6px',
                                  borderRadius: '4px',
                                  pointerEvents: 'none',
                                }}
                              >
                                {row.arrobas.toFixed(1).replace('.', ',')} @
                              </div>
                            )}
                          </div>
                          {row.isTimeTravelWarning && (
                            <div style={{ fontSize: '10px', fontWeight: 800, color: '#b45309' }}>
                              Histórica: não muda o peso atual
                            </div>
                          )}
                          {row.dateError && (
                            <div
                              role="alert"
                              style={{ fontSize: '10px', fontWeight: 800, color: '#ef4444' }}
                            >
                              {row.dateError}
                            </div>
                          )}
                          {row.outOfRange && (
                            <div
                              role="alert"
                              style={{ fontSize: '10px', fontWeight: 800, color: '#ef4444' }}
                            >
                              Use entre{' '}
                              {
                                limitesDePesagem(
                                  row.categoria,
                                  row.isTimeTravelWarning ? 0 : row.lastWeight
                                ).min
                              }{' '}
                              e{' '}
                              {
                                limitesDePesagem(
                                  row.categoria,
                                  row.isTimeTravelWarning ? 0 : row.lastWeight
                                ).max
                              }{' '}
                              kg
                            </div>
                          )}
                        </div>
                      </td>

                      <td style={{ padding: '12px 16px', fontWeight: 800, textAlign: 'center' }}>
                        {row.newWeight && !row.isTimeTravelWarning ? (
                          <div
                            style={{
                              display: 'flex',
                              flexDirection: 'column',
                              alignItems: 'center',
                            }}
                          >
                            <span
                              style={{
                                fontSize: '13px',
                                fontWeight: 900,
                                color:
                                  row.evolucao > 0
                                    ? '#10b981'
                                    : row.evolucao < 0
                                      ? '#ef4444'
                                      : 'hsl(var(--text-muted))',
                              }}
                            >
                              {row.evolucao > 0 ? '+' : ''}
                              {row.evolucao.toFixed(2).replace('.', ',')} kg
                            </span>
                          </div>
                        ) : (
                          <span style={{ color: 'hsl(var(--text-muted) / 0.5)', fontSize: '12px' }}>
                            --
                          </span>
                        )}
                      </td>

                      <td style={{ padding: '12px 16px', fontWeight: 800, textAlign: 'center' }}>
                        {row.newWeight && !row.isTimeTravelWarning && row.hasGmd ? (
                          <div
                            style={{
                              display: 'flex',
                              flexDirection: 'column',
                              alignItems: 'center',
                            }}
                          >
                            <span
                              style={{
                                fontSize: '13px',
                                fontWeight: 900,
                                color:
                                  row.gmd > 0
                                    ? '#10b981'
                                    : row.gmd < 0
                                      ? '#ef4444'
                                      : 'hsl(var(--text-muted))',
                              }}
                            >
                              {row.gmd > 0 ? '+' : ''}
                              {row.gmd.toFixed(3).replace('.', ',')} kg/d
                            </span>
                            {row.gmdAjustado && (
                              <span
                                title={textoGmdAjustado(quebraJejumPct)}
                                style={{
                                  fontSize: '9px',
                                  fontWeight: 800,
                                  color: 'hsl(38 92% 40%)',
                                  background: 'hsl(38 92% 50% / 0.12)',
                                  borderRadius: '6px',
                                  padding: '1px 5px',
                                  marginTop: '2px',
                                  cursor: 'help',
                                }}
                              >
                                ajustado
                              </span>
                            )}
                          </div>
                        ) : (
                          <span
                            style={{ color: 'hsl(var(--text-muted) / 0.5)', fontSize: '12px' }}
                            title={
                              row.newWeight && !row.isTimeTravelWarning
                                ? 'Sem GMD: não há pesagem anterior em outro dia. Registre a pesagem de entrada do animal para o GMD ser calculado.'
                                : undefined
                            }
                          >
                            --
                          </span>
                        )}
                      </td>

                      <td style={{ padding: '12px 16px', textAlign: 'center' }}>
                        {!isPesado ? (
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              padding: '4px 10px',
                              background: 'hsl(var(--bg-main))',
                              borderRadius: '12px',
                            }}
                          >
                            Pendente
                          </span>
                        ) : row.dateError ? (
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: '#ef4444',
                              padding: '4px 10px',
                              background: 'rgba(239, 68, 68, 0.1)',
                              borderRadius: '12px',
                            }}
                          >
                            Bloqueado (Data)
                          </span>
                        ) : row.outOfRange ? (
                          <span
                            title={`Faixa esperada para ${row.categoria || 'a categoria'}: ${limitesDePesagem(row.categoria, row.lastWeight).min}–${limitesDePesagem(row.categoria, row.lastWeight).max} kg`}
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: '#ef4444',
                              padding: '4px 10px',
                              background: 'rgba(239, 68, 68, 0.1)',
                              borderRadius: '12px',
                            }}
                          >
                            Fora da faixa
                          </span>
                        ) : row.isTypoWarning ? (
                          <div
                            style={{
                              display: 'flex',
                              flexDirection: 'column',
                              alignItems: 'center',
                              gap: '4px',
                            }}
                          >
                            <span
                              style={{
                                fontSize: '11px',
                                fontWeight: 700,
                                color: 'hsl(38 92% 50%)',
                                padding: '4px 10px',
                                background: 'hsl(38 92% 50% / 0.1)',
                                borderRadius: '12px',
                                display: 'flex',
                                alignItems: 'center',
                                gap: '4px',
                                justifyContent: 'center',
                              }}
                            >
                              <AlertTriangle size={12} /> Divergência
                            </span>
                            <span
                              style={{
                                fontSize: '9px',
                                fontWeight: 800,
                                color: 'hsl(38 92% 50%)',
                              }}
                            >
                              {(() => {
                                const seta = row.evolucao > 0 ? '↑' : '↓';
                                const variacaoAlta =
                                  row.lastWeight > 0 &&
                                  classifyVariation((row.evolucao / row.lastWeight) * 100) ===
                                    'confirm';
                                // Só o GMD é impossível (variação % pequena em poucos dias): o rótulo
                                // antigo "Variação > 30%" era falso nesse caso.
                                return variacaoAlta
                                  ? `Variação > 30% ${seta}`
                                  : `GMD > ${GMD_MAX_PLAUSIVEL} kg/dia ${seta}`;
                              })()}
                            </span>
                          </div>
                        ) : row.isAbate ? (
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 800,
                              color: '#10b981',
                              padding: '4px 10px',
                              background: 'rgba(16, 185, 129, 0.1)',
                              borderRadius: '12px',
                              display: 'flex',
                              alignItems: 'center',
                              gap: '4px',
                              justifyContent: 'center',
                            }}
                          >
                            🏆 Ponto de Abate
                          </span>
                        ) : row.diasParaAbate !== null ? (
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 800,
                              color: 'hsl(var(--brand))',
                              padding: '4px 10px',
                              background: 'hsl(var(--brand) / 0.1)',
                              borderRadius: '12px',
                            }}
                          >
                            ⏳ Faltam {row.diasParaAbate}d
                          </span>
                        ) : (
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: '#10b981',
                              padding: '4px 10px',
                              background: 'rgba(16, 185, 129, 0.1)',
                              borderRadius: '12px',
                            }}
                          >
                            Pesado
                          </span>
                        )}
                      </td>
                      <td style={{ padding: '12px 8px', textAlign: 'center' }}>
                        <input
                          type="text"
                          inputMode="numeric"
                          maxLength={1}
                          aria-label={`ECC do animal ${row.brinco}`}
                          value={row.ecc ?? ''}
                          disabled={isSubmitting}
                          onChange={(e) => patchRow(row.animal_id, { ecc: e.target.value })}
                          style={{
                            width: '42px',
                            padding: '6px',
                            textAlign: 'center',
                            borderRadius: '8px',
                            border:
                              row.ecc && !eccValido(row.ecc)
                                ? '1.5px solid #ef4444'
                                : '1px solid hsl(var(--border))',
                            background: 'hsl(var(--bg-card))',
                            color: 'hsl(var(--text-main))',
                            fontWeight: 700,
                          }}
                        />
                      </td>
                      <td style={{ padding: '12px 8px', textAlign: 'center' }}>
                        <select
                          aria-label={`Lote de destino do animal ${row.brinco}`}
                          value={destinoDaLinha(row)}
                          disabled={isSubmitting}
                          onChange={(e) =>
                            patchRow(row.animal_id, { destinoManual: e.target.value })
                          }
                          title={
                            faixas.some(faixaValida)
                              ? `Faixas: ${faixas
                                  .filter(faixaValida)
                                  .map((f) => rotuloFaixa(f))
                                  .join(' · ')}`
                              : undefined
                          }
                          style={{
                            maxWidth: '150px',
                            padding: '6px',
                            borderRadius: '8px',
                            border: '1px solid hsl(var(--border))',
                            background: 'hsl(var(--bg-card))',
                            color: 'hsl(var(--text-main))',
                            fontSize: '11px',
                            fontWeight: 700,
                          }}
                        >
                          <option value="">Fica onde está</option>
                          {lots
                            .filter((l) => l.id !== row.lote_id)
                            .map((l) => (
                              <option key={l.id} value={l.id}>
                                {l.nome}
                              </option>
                            ))}
                        </select>
                      </td>
                      <td style={{ padding: '12px 8px', textAlign: 'center' }}>
                        <input
                          type="checkbox"
                          aria-label={`Castrar o animal ${row.brinco}`}
                          disabled={isSubmitting || !ehCastravel(row)}
                          title={
                            ehCastravel(row) ? undefined : 'Só macho inteiro pode ser castrado.'
                          }
                          checked={!!row.castrar && ehCastravel(row)}
                          onChange={(e) => patchRow(row.animal_id, { castrar: e.target.checked })}
                        />
                      </td>
                      <td style={{ padding: '12px 8px', textAlign: 'center' }}>
                        <input
                          type="checkbox"
                          aria-label={`Desmamar o animal ${row.brinco}`}
                          disabled={isSubmitting || !row.data_nascimento}
                          title={row.data_nascimento ? undefined : 'Sem data de nascimento.'}
                          checked={!!row.desmamar}
                          onChange={(e) => patchRow(row.animal_id, { desmamar: e.target.checked })}
                        />
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          )}
        </div>

        {/* #7 â€” Summary panel before save */}
        {showSummary && filledCount > 0 && (
          <div
            ref={resumoRef}
            style={{
              padding: '16px 20px',
              background:
                'linear-gradient(135deg, hsl(var(--brand) / 0.06) 0%, hsl(var(--brand) / 0.02) 100%)',
              borderTop: '1.5px dashed hsl(var(--brand) / 0.3)',
              borderBottom: '1px solid hsl(var(--border) / 0.5)',
            }}
          >
            <div
              style={{ display: 'flex', alignItems: 'center', gap: '10px', marginBottom: '12px' }}
            >
              <BarChart2 size={16} style={{ color: 'hsl(var(--brand))' }} />
              <span
                style={{
                  fontSize: '12px',
                  fontWeight: 900,
                  color: 'hsl(var(--brand))',
                }}
              >
                Resumo da Sessão — Confirme antes de salvar
              </span>
            </div>
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: 'repeat(5, 1fr)',
                gap: '16px',
                marginBottom: '12px',
              }}
            >
              {[
                {
                  label: 'Pesados',
                  value: `${filledCount}/${rows.length}`,
                  color: 'hsl(var(--brand))',
                },
                {
                  label: 'Pendentes',
                  value: quantos(pendingCount, 'animal', 'animais'),
                  color: pendingCount > 0 ? 'hsl(38 92% 50%)' : '#10b981',
                },
                {
                  label: 'Peso Médio',
                  value: `${avgNewWeight.toFixed(1).replace('.', ',')} kg`,
                  color: 'hsl(var(--text-main))',
                },
                {
                  label: 'GMD Médio',
                  value: `${avgGmd.toFixed(2).replace('.', ',')} kg/dia`,
                  color: avgGmd >= 0.8 ? '#10b981' : avgGmd >= 0.4 ? 'hsl(38 92% 50%)' : '#ef4444',
                },
                {
                  label: 'Ganho Total',
                  value: `${totalGain >= 0 ? '+' : ''}${totalGain.toFixed(1).replace('.', ',')} kg`,
                  color: totalGain >= 0 ? '#10b981' : '#ef4444',
                },
              ].map((s, i) => (
                <div key={i} style={{ textAlign: 'center' }}>
                  <div
                    style={{
                      fontSize: '10px',
                      fontWeight: 700,
                      color: 'hsl(var(--text-muted))',
                      marginBottom: '4px',
                    }}
                  >
                    {s.label}
                  </div>
                  <div style={{ fontSize: '16px', fontWeight: 900, color: s.color }}>{s.value}</div>
                </div>
              ))}
            </div>
            {pendingCount > 0 && (
              <div
                style={{
                  fontSize: '11px',
                  fontWeight: 700,
                  color: 'hsl(38 92% 50%)',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '6px',
                }}
              >
                <AlertTriangle size={12} />
                {quantos(
                  pendingCount,
                  'animal sem peso fica de fora',
                  'animais sem peso ficam de fora'
                )}
                . {quantos(filledCount, 'pesagem será salva', 'pesagens serão salvas')}.
              </div>
            )}
            <div style={{ display: 'flex', gap: '10px', marginTop: '12px' }}>
              <button
                type="button"
                onClick={() => setShowSummary(false)}
                style={{
                  padding: '8px 16px',
                  borderRadius: '10px',
                  border: '1px solid hsl(var(--border))',
                  background: 'transparent',
                  color: 'hsl(var(--text-muted))',
                  fontSize: '12px',
                  fontWeight: 700,
                  cursor: 'pointer',
                }}
              >
                Voltar e Corrigir
              </button>
              <button
                type="button"
                onClick={handleSubmit}
                disabled={isSubmitting}
                style={{
                  padding: '8px 20px',
                  borderRadius: '10px',
                  border: 'none',
                  background: 'hsl(var(--brand))',
                  color: '#fff',
                  fontSize: '12px',
                  fontWeight: 900,
                  cursor: 'pointer',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '6px',
                }}
              >
                {isSubmitting ? <Loader2 size={13} className="spin" /> : <CheckCircle2 size={13} />}
                Confirmar e salvar {quantos(filledCount, 'pesagem', 'pesagens')}
              </button>
            </div>
          </div>
        )}
      </div>
      {brincoTroca && (
        <TrocarBrincoCurral
          animal={{ id: brincoTroca.animal_id, brinco: brincoTroca.brinco }}
          tenantId={activeTenantId as string}
          userId={null}
          onClose={() => setBrincoTroca(null)}
          onTrocado={({ tipo, valor }) =>
            patchRow(
              brincoTroca.animal_id,
              tipo === 'MANEJO' ? { brinco: valor } : { brinco_eletronico: valor }
            )
          }
        />
      )}
    </SidePanel>
  );
};
