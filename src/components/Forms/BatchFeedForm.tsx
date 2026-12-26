import { decimal, quantia } from '../../utils/format';
import { concordar } from '../../lib/concordar';
import React, { useState, useEffect, useMemo, useRef } from 'react';
import { SidePanel } from '../Layout/SidePanel';
import { SearchableSelect } from './SearchableSelect';
import { dietaDoPlanoNoDia } from './ConfinementExtras';
import { supabase } from '../../lib/supabase';
import { useNutricaoParametros } from '../../hooks/useNutricaoParametros';
import {
  cronogramaAdaptacao,
  diaDoCiclo,
  ultimoDepositoPorProduto,
} from '../../utils/dietaNutricao';
import { useTenant } from '../../contexts/TenantContext';
import { soDaEspecie } from '../../constants/especies';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { lerTudo, fetchAllRows } from '../../utils/supabasePaging';
import { fatorKg } from '../../utils/zootecnia';
import {
  eficienciaNoAlvo,
  eficienciaTrato,
  previstoDoDia,
  proximoNumeroTrato,
  type CochoDia,
  type PrevistoDia,
} from '../../utils/cocho';
import { rotuloConsumo, unidadeConsumo } from '../../utils/dietaComposicao';
import { aplicarCustoAtual } from '../../utils/dietaCustoAtual';
import { motion, AnimatePresence } from 'framer-motion';
import toast from 'react-hot-toast';
import {
  Wheat,
  FileText,
  Plus,
  Trash2,
  Tag,
  Layers,
  CheckCircle2,
  ChevronRight,
  ArrowLeft,
  ArrowRight,
  AlertTriangle,
  Info,
  Package,
  Users,
  Scale,
  TrendingUp,
  TrendingDown,
  Minus,
  ListChecks,
  Loader2,
  Download,
} from 'lucide-react';
import { DateInput } from '../../components/Form/DateInput';
import { useConfirm } from '../../contexts/ConfirmContext';
import { desvioDoPrevisto, materiaSecaExcessiva } from '../../utils/desvioTrato';
import { hojeBrasilia } from '../../utils/date';
import { CampoNumero } from '../Form/CampoNumero';

// ─── Types ────────────────────────────────────────────────────────────────────

interface BatchFeedFormProps {
  isOpen: boolean;
  onClose: () => void;
  /** Pode devolver uma promise: o formulário fica "ocupado" até ela resolver. */
  onSubmit: (data: any[]) => void | Promise<void>;
}

interface LoteData {
  id: string;
  nome: string;
  num_animais?: number;
  peso_medio?: number;
}

interface FeedLine {
  id: string;
  lote_id: string;
  animal_id: string;
  quantidade_kg: string;
  previsto_kg: string;
  /** O usuário digitou o previsto: não recalcular por cima. */
  previsto_manual?: boolean;
}

interface Dieta {
  id: string;
  nome: string;
  tipo: string;
  consumo_esperado?: number;
  consumo_unidade?: string | null;
  percentual_ms?: number;
  custo_por_kg?: number;
  ingredientes?: any[];
  data_vigencia?: string | null;
  vigencia_bloqueante?: boolean | null;
}

/** Saldo de um insumo no depósito escolhido, já em kg (null = unidade sem conversão). */
interface SaldoInsumo {
  saldoKg: number | null;
  unidade: string;
  aproximado: boolean; // true = veio de produtos.estoque_atual (total, não por depósito)
}

/** Dieta com vigência bloqueante só pode ser usada a partir da data de vigência. */
const dietaBloqueadaNaData = (d: Dieta, dataTrato: string): boolean =>
  !!d.vigencia_bloqueante && !!d.data_vigencia && !!dataTrato && dataTrato < d.data_vigencia;

const fmtDataBR = (iso?: string | null) => (iso ? iso.split('-').reverse().join('/') : '');

interface Produto {
  id: string;
  nome: string;
  estoque_atual: number;
  unidade_medida: string;
}

type Etapa = 0 | 1 | 2;

// ─── Etapas ──────────────────────────────────────────────────────────────────

const ETAPAS = [
  { id: 0, icon: Tag, nome: '1. Dados do Trato', descricao: 'Data, dieta e depósito de origem' },
  {
    id: 1,
    icon: Layers,
    nome: '2. Distribuição por Lote',
    descricao: 'Quantidade consumida por lote/curral',
  },
  {
    id: 2,
    icon: CheckCircle2,
    nome: '3. Revisão & Confirmação',
    descricao: 'Resumo de estoque e custo antes de confirmar',
  },
];

// ─── Helpers ─────────────────────────────────────────────────────────────────

const fmtKg = (v: number) => `${decimal(v, 1)} kg`;

// Data local (yyyy-mm-dd), sem o deslocamento de fuso do toISOString().
const hojeLocal = (): string => hojeBrasilia();
const fmtBrl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

// Hora local HH:MM, para o horário do trato já vir preenchido.
const agoraHHMM = (): string => {
  const d = new Date();
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
};

// ─── Componente ───────────────────────────────────────────────────────────────

export const BatchFeedForm: React.FC<BatchFeedFormProps> = ({ isOpen, onClose, onSubmit }) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter, activeFarmId, especieId } = useFarmFilter();
  const { confirm } = useConfirm();

  // ─── Step state ────────────────────────────────────────────────────────────
  const [etapa, setEtapa] = useState<Etapa>(0);
  const [stepError, setStepError] = useState<string | null>(null);

  // ─── Form data ─────────────────────────────────────────────────────────────
  const [dataTrato, setDataTrato] = useState(hojeLocal);
  const [dietaId, setDietaId] = useState('');
  const [depositoId, setDepositoId] = useState('');
  const [observacoes, setObservacoes] = useState('');
  const [numeroTrato, setNumeroTrato] = useState(1);
  const [tratosNoDia, setTratosNoDia] = useState(1);
  const [horario, setHorario] = useState(agoraHHMM);
  const [cocho, setCocho] = useState<CochoDia | null>(null);
  // O usuário escolheu número/total de tratos: a carga do quadro não mexe mais neles.
  const numeracaoManual = useRef(false);
  const [mode, setMode] = useState<'LOTE' | 'ANIMAL'>('LOTE');
  const [items, setItems] = useState<FeedLine[]>([]);

  // ─── Reference data ────────────────────────────────────────────────────────
  const [loading, setLoading] = useState(false);
  const [loadingLotes, setLoadingLotes] = useState(false);
  const [lotes, setLotes] = useState<LoteData[]>([]);
  /** Dieta vigente de cada lote (lotes.dieta_id: a do último trato lançado). */
  const [dietaPorLote, setDietaPorLote] = useState<Record<string, string>>({});
  const [repetindo, setRepetindo] = useState(false);
  /** CONF-05: plano de dietas do ciclo de confinamento ativo de cada lote. */
  const [planoPorLote, setPlanoPorLote] = useState<
    Record<
      string,
      { inicio: string; plano: { dieta_id: string; do_dia: number; ate_dia: number | null }[] }
    >
  >({});
  const [animais, setAnimais] = useState<any[]>([]);
  const [dietas, setDietas] = useState<Dieta[]>([]);
  const [depositos, setDepositos] = useState<any[]>([]);
  const [produtos, setProdutos] = useState<Produto[]>([]);
  const [saldos, setSaldos] = useState<Record<string, SaldoInsumo>>({});
  // NUT-06: depósito próprio de um insumo (produto_id -> depósito). Sem entrada vale o do cabeçalho.
  const [depositoPorInsumo, setDepositoPorInsumo] = useState<Record<string, string>>({});
  const [loadingSaldos, setLoadingSaldos] = useState(false);
  // BOV-B-18: depósito usado da última vez em cada insumo, e motivo do trato repetido.
  const [ultimoDeposito, setUltimoDeposito] = useState<Record<string, string>>({});
  const [motivoRepeticao, setMotivoRepeticao] = useState('');
  /** BOV-B-17: início do ciclo de confinamento de cada lote (para a adaptação). */
  const [inicioPorLote, setInicioPorLote] = useState<Record<string, string>>({});
  const { limites, exigirMotivoRepetido } = useNutricaoParametros();
  const submittingRef = useRef(false);

  // ─── Derived ───────────────────────────────────────────────────────────────
  const selectedDieta = useMemo(
    () => dietas.find((d) => String(d.id) === String(dietaId)) || null,
    [dietas, dietaId]
  );
  const selectedDeposito = useMemo(
    () => depositos.find((d) => String(d.id) === String(depositoId)) || null,
    [depositos, depositoId]
  );

  // ─── Reset on open ─────────────────────────────────────────────────────────
  useEffect(() => {
    if (!isOpen) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- reset do formulário ao abrir o modal
    setEtapa(0);
    setStepError(null);
    setDietaId('');
    setDepositoId('');
    setObservacoes('');
    setItems([]);
    setSaldos({});
    setDepositoPorInsumo({});
    setUltimoDeposito({});
    setMotivoRepeticao('');
    setMode('LOTE');
    setDataTrato(hojeLocal());
    setHorario(agoraHHMM());
    setNumeroTrato(1);
    setTratosNoDia(1);
    setCocho(null);
    numeracaoManual.current = false;
    // eslint-disable-next-line react-hooks/immutability -- fetchData é declarada mais abaixo; só é chamada após a montagem
    fetchData();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen]);

  // ─── Saldo real por depósito (só ao chegar na revisão) ─────────────────────
  // O servidor barra saldo negativo por produto+depósito (trigger). A tela usava
  // produtos.estoque_atual (total de todos os depósitos, na unidade do produto,
  // rotulado como kg). Agora consulta o saldo do depósito escolhido e converte
  // para kg; se a RPC ainda não existir no banco, cai no total (marcado aprox.).
  useEffect(() => {
    if (!isOpen || etapa !== 2 || !selectedDieta || !depositoId) {
      return;
    }
    const produtoIds = Array.from(
      new Set(
        (selectedDieta.ingredientes || [])
          .map((c: any) => c?.produto_id)
          .filter(Boolean)
          .map(String)
      )
    );
    if (produtoIds.length === 0) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- limpa saldos quando a dieta não tem insumos
      setSaldos({});
      return;
    }

    let cancelled = false;
    (async () => {
      setLoadingSaldos(true);
      // Um depósito por insumo (NUT-06): agrupa os produtos por depósito e consulta cada grupo.
      const porDeposito: Record<string, string[]> = {};
      produtoIds.forEach((pid) => {
        const dep = depositoPorInsumo[pid] || depositoId || ultimoDeposito[pid];
        (porDeposito[dep] = porDeposito[dep] || []).push(pid);
      });
      const next: Record<string, SaldoInsumo> = {};
      for (const [dep, ids] of Object.entries(porDeposito)) {
        const { data, error } = await (supabase as any).rpc('get_saldo_insumos_deposito', {
          p_tenant_id: activeTenantId,
          p_deposito_id: dep,
          p_produto_ids: ids,
        });
        if (cancelled) {
          return;
        }
        if (!error && Array.isArray(data)) {
          data.forEach((r: any) => {
            next[String(r.produto_id)] = {
              saldoKg: r.saldo_kg == null ? null : Number(r.saldo_kg),
              unidade: r.unidade || 'kg',
              aproximado: false,
            };
          });
        } else {
          produtos.forEach((p) => {
            if (!ids.includes(String(p.id))) {
              return;
            }
            const f = fatorKg(p.unidade_medida);
            next[String(p.id)] = {
              saldoKg: f == null ? null : Number(p.estoque_atual || 0) * f,
              unidade: p.unidade_medida || 'kg',
              aproximado: true,
            };
          });
        }
      }
      setSaldos(next);
      setLoadingSaldos(false);
    })();
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, etapa, dietaId, depositoId, depositoPorInsumo, ultimoDeposito]);

  // BOV-B-18: cada insumo começa no depósito do seu último trato.
  useEffect(() => {
    const ids = (selectedDieta?.ingredientes || [])
      .map((c: any) => String(c?.produto_id ?? ''))
      .filter(Boolean);
    if (!isOpen || ids.length === 0 || depositos.length === 0) {
      return;
    }
    let cancelado = false;
    (async () => {
      try {
        const { data, error } = await applyFarmFilter(
          supabase
            .from('movimentacoes_estoque')
            .select('produto_id, deposito_id')
            .eq('tenant_id', activeTenantId)
            .eq('tipo', 'SAIDA')
            .like('origem_destino', 'Trato Animal%')
            .in('produto_id', ids)
            .order('data_movimentacao', { ascending: false })
            .limit(200)
        );
        if (!cancelado && !error) {
          setUltimoDeposito(
            ultimoDepositoPorProduto(
              (data as any[]) || [],
              depositos.map((d) => String(d.id))
            )
          );
        }
      } catch {
        // sem o histórico vale o depósito do cabeçalho
      }
    })();
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, selectedDieta, depositos, activeTenantId]);

  // Trocou a dieta ou o depósito do cabeçalho: os depósitos por insumo voltam ao padrão.
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- zera os depósitos por insumo ao mudar dieta/cabeçalho
    setDepositoPorInsumo({});
  }, [dietaId, depositoId]);

  // ─── Cocho e tratos já lançados na data do trato ───────────────────────────
  useEffect(() => {
    if (!isOpen || !dataTrato || !activeTenantId) {
      return;
    }
    let cancelado = false;
    (async () => {
      const { data, error } = await (supabase as any).rpc('get_cocho_dia', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: activeFarmId || null,
        p_data: dataTrato,
      });
      if (cancelado) {
        return;
      }
      // Sem o quadro (sem rede, por exemplo) o previsto sai do consumo esperado da dieta.
      const quadro = error ? null : (data as CochoDia | null);
      setCocho(quadro);
      if (!quadro || numeracaoManual.current) {
        return;
      }
      const tratados = quadro.lotes.filter((l) => l.base || l.hoje.tratos > 0);
      const lancados = quadro.lotes.flatMap((l) => l.hoje.numeros);
      const maior = lancados.length ? Math.max(...lancados) : 0;
      // Trato em andamento (ainda falta lote): continua nele; senão, passa para o próximo.
      const faltaLote = maior > 0 && tratados.some((l) => !l.hoje.numeros.includes(maior));
      const numero = faltaLote ? maior : proximoNumeroTrato(lancados);
      const noDia = Math.max(1, ...quadro.lotes.map((l) => Number(l.base?.tratos_no_dia) || 1));
      setNumeroTrato(numero);
      setTratosNoDia(Math.min(6, Math.max(noDia, numero)));
    })();
    return () => {
      cancelado = true;
    };
  }, [isOpen, dataTrato, activeTenantId, activeFarmId]);

  const ehSal = unidadeConsumo(selectedDieta) === 'G_CAB_DIA';

  const previstoDoLote = (loteId: string): PrevistoDia | null => {
    const lote = lotes.find((l) => String(l.id) === String(loteId));
    return lote
      ? previstoDoDia(
          lote,
          selectedDieta,
          cocho?.lotes.find((c) => c.lote_id === String(loteId))
        )
      : null;
  };
  // Previsto DESTE trato: o do dia dividido pelo número de tratos do dia.
  const previstoTexto = (loteId: string): string => {
    const p = previstoDoLote(loteId);
    return p ? (p.kg / (ehSal ? 1 : tratosNoDia)).toFixed(1) : '';
  };

  // Dieta, cocho ou número de tratos mudou: refaz o previsto que o usuário não digitou.
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- previsto derivado de dieta, cocho e tratos no dia
    setItems((prev) =>
      prev.length === 0
        ? prev
        : prev.map((item) =>
            item.previsto_manual ? item : { ...item, previsto_kg: previstoTexto(item.lote_id) }
          )
    );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [dietaId, selectedDieta, cocho, tratosNoDia, lotes]);

  // ─── Fetch all reference data ──────────────────────────────────────────────
  const fetchData = async () => {
    setLoadingLotes(true);
    try {
      void (async () => {
        try {
          const { data, error } = await applyFarmFilter(
            supabase
              .from('lotes')
              .select('id, dieta_id')
              .eq('tenant_id', activeTenantId)
              .eq('status', 'ATIVO')
          );
          if (!error) {
            setDietaPorLote(
              Object.fromEntries(
                (data || [])
                  .filter((l: any) => l.dieta_id)
                  .map((l: any) => [String(l.id), String(l.dieta_id)])
              )
            );
          }
        } catch {
          // sem a dieta vigente o formulário funciona como antes
        }
        try {
          const { data: ciclos } = await applyFarmFilter(
            supabase
              .from('confinamento')
              .select('lote_id, data_inicio, plano_dietas')
              .eq('tenant_id', activeTenantId)
              .neq('status', 'archived')
              .is('deleted_at', null)
              .not('lote_id', 'is', null)
          );
          setInicioPorLote(
            Object.fromEntries(
              (ciclos || [])
                .filter((c: any) => c.data_inicio)
                .map((c: any) => [String(c.lote_id), String(c.data_inicio)])
            )
          );
          setPlanoPorLote(
            Object.fromEntries(
              (ciclos || [])
                .filter((c: any) => Array.isArray(c.plano_dietas) && c.plano_dietas.length > 0)
                .map((c: any) => [
                  String(c.lote_id),
                  { inicio: String(c.data_inicio), plano: c.plano_dietas },
                ])
            )
          );
        } catch {
          // sem o plano não há aviso; o trato segue normalmente
        }
      })();
      const [lotesRes, animaisRes, dietasRes, depRes, prodRes] = await Promise.all([
        soDaEspecie(
          applyFarmFilter(
            supabase
              .from('lotes')
              .select('id, nome, capacidade')
              .eq('tenant_id', activeTenantId)
              .eq('status', 'ATIVO')
          ),
          especieId
        ),
        // O PostgREST corta em 1000 linhas: com rebanho maior, lotes grandes apareciam
        // com menos animais (e o trato dividia o custo por um número errado).
        fetchAllRows<any>((a, b) =>
          soDaEspecie(
            applyFarmFilter(
              supabase
                .from('animais')
                .select(
                  'id, brinco, brinco_eletronico, raca, categoria, lote_id, peso_atual, lote_compra:lote_compra_id(status)'
                )
                .eq('tenant_id', activeTenantId)
                // Animal em quarentena come desde o primeiro dia (mesma regra do servidor).
                .in('status', ['ATIVO', 'QUARENTENA'])
                .is('deleted_at', null)
                .order('id', { ascending: true }) as any
            ) as any,
            especieId
          ).range(a, b)
        ).then((data) => ({
          // Compra que ainda não chegou: o animal não está na fazenda para comer.
          data: data.filter(
            (a) =>
              !['PENDENTE', 'EM_TRANSITO'].includes(
                String(a.lote_compra?.status ?? '').toUpperCase()
              )
          ),
          error: null,
        })),
        applyFarmFilter(
          supabase
            .from('dietas')
            .select('*')
            .eq('tenant_id', activeTenantId)
            .eq('status', 'active')
            .is('deleted_at', null)
        ),
        applyFarmFilter(
          supabase
            .from('depositos')
            .select('id, nome, de_terceiros, proprietario_nome')
            .eq('tenant_id', activeTenantId)
            .eq('status', 'ativo')
            .is('deleted_at', null)
        ),
        lerTudo<any>(
          applyFarmFilter(
            supabase
              .from('produtos')
              .select('id, nome, estoque_atual, unidade, unidade_medida')
              .eq('tenant_id', activeTenantId)
              .is('deleted_at', null)
              .order('nome')
              .order('id')
          )
        ),
      ]);

      const animaisData: any[] = animaisRes.data || [];

      // Enrich lots with actual animal count and average weight from animais table
      const enrichedLotes: LoteData[] = (lotesRes.data || []).map((l: any) => {
        const lotAnimais = animaisData.filter((a) => String(a.lote_id) === String(l.id));
        const weights = lotAnimais.map((a) => Number(a.peso_atual || 0)).filter((w) => w > 0);
        return {
          id: l.id,
          nome: l.nome,
          num_animais: lotAnimais.length,
          peso_medio: weights.length > 0 ? weights.reduce((s, w) => s + w, 0) / weights.length : 0,
        };
      });

      setLotes(enrichedLotes);
      setAnimais(animaisData);
      setDietas((await aplicarCustoAtual(supabase, dietasRes.data || [])) as any);
      setDepositos(depRes.data || []);
      // O cadastro de produto grava a unidade em `unidade`; `unidade_medida` é a coluna antiga
      // (vazia na maioria dos itens). Vale a que estiver preenchida, com `unidade` na frente.
      setProdutos(
        (prodRes.data || []).map((p: any) => ({
          ...p,
          unidade_medida: (p.unidade || '').trim() || p.unidade_medida || '',
        }))
      );
    } finally {
      setLoadingLotes(false);
    }
  };

  // ─── CRUD lines ────────────────────────────────────────────────────────────
  const handleAddItem = () => {
    setItems((prev) => [
      ...prev,
      {
        id: Date.now().toString(),
        lote_id: '',
        animal_id: '',
        quantidade_kg: '',
        previsto_kg: '',
      },
    ]);
  };

  // Escolher o lote já no passo 1: a dieta vigente do lote preenche sozinha (continua editável)
  // e o lote entra na distribuição do passo 2.
  // CONF-05: compara a dieta escolhida com a do plano do ciclo no dia do trato (só aviso, não bloqueia).
  const avisosPlano = (() => {
    if (!dietaId || !dataTrato) {
      return [] as string[];
    }
    const out: string[] = [];
    for (const item of items) {
      const p = planoPorLote[String(item.lote_id)];
      if (!p) {
        continue;
      }
      const dia =
        Math.round(
          (new Date(`${dataTrato}T00:00:00`).getTime() -
            new Date(`${p.inicio}T00:00:00`).getTime()) /
            86400000
        ) + 1;
      const prevista = dietaDoPlanoNoDia(p.plano, dia);
      if (prevista && prevista !== String(dietaId)) {
        const nomeLote = lotes.find((l) => String(l.id) === String(item.lote_id))?.nome ?? 'lote';
        const nomeDieta = dietas.find((d) => String(d.id) === prevista)?.nome ?? 'outra dieta';
        out.push(`O plano do ciclo de ${nomeLote} prevê "${nomeDieta}" no dia ${dia}.`);
      }
    }
    return out;
  })();

  const handleEscolherLotePasso1 = (loteId: string) => {
    if (!loteId) {
      return;
    }
    const vigente = dietaPorLote[loteId];
    if (vigente && dietas.some((d) => String(d.id) === vigente)) {
      setDietaId(vigente);
    }
    setItems((prev) =>
      prev.some((i) => String(i.lote_id) === loteId)
        ? prev
        : [
            ...prev.filter((i) => i.lote_id),
            {
              id: Date.now().toString(),
              lote_id: loteId,
              animal_id: '',
              quantidade_kg: '',
              previsto_kg: '',
            },
          ]
    );
  };

  const handleRemoveItem = (id: string) => {
    setItems((prev) => prev.filter((item) => item.id !== id));
  };

  const updateItem = (id: string, field: string, value: any) => {
    setItems((prev) =>
      prev.map((item) => {
        if (item.id !== id) {
          return item;
        }
        const updated = { ...item, [field]: value };
        if (field === 'lote_id') {
          updated.previsto_kg = previstoTexto(String(value));
          updated.previsto_manual = false;
          const vigente = dietaPorLote[String(value)];
          if (vigente && !dietaId && dietas.some((d) => String(d.id) === vigente)) {
            setDietaId(vigente);
          }
        }
        if (field === 'previsto_kg') {
          updated.previsto_manual = true;
        }
        return updated;
      })
    );
  };

  // ─── Load all active lots ─────────────────────────────────────────────────
  const handleLoadAllLotes = () => {
    const existing = new Set(items.map((i) => i.lote_id));
    const candidatos = lotes.filter((l) => !existing.has(String(l.id)));
    // Lote sem animais ativos ou em quarentena não recebe trato (o servidor recusa): não carrega,
    // senão o usuário teria que apagar a linha à mão antes de conseguir avançar.
    const toAdd = candidatos.filter((l) => (l.num_animais ?? 0) > 0);
    const vazios = candidatos.length - toAdd.length;
    if (vazios > 0) {
      toast(
        concordar(`${vazios} lote(s) sem animais ativos ou em quarentena não foram carregados.`),
        {
          icon: 'ℹ️',
        }
      );
    }
    const newLines: FeedLine[] = toAdd.map((l) => ({
      id: `${l.id}-${Date.now()}`,
      lote_id: String(l.id),
      animal_id: '',
      quantidade_kg: '',
      previsto_kg: previstoTexto(String(l.id)),
    }));
    setItems((prev) => [...prev, ...newLines]);
  };

  // ─── NUT-09: repetir o último trato da dieta e ficha do dia ────────────────
  const handleRepetirUltimoTrato = async () => {
    if (!dietaId) {
      toast.error('Escolha a dieta primeiro.');
      return;
    }
    setRepetindo(true);
    try {
      const { data: ult, error: errUlt } = await applyFarmFilter(
        supabase
          .from('tratos')
          .select('data')
          .eq('tenant_id', activeTenantId)
          .eq('dieta_id', dietaId)
          .not('lote_id', 'is', null)
          .order('data', { ascending: false })
          .limit(1)
      );
      if (errUlt) {
        throw errUlt;
      }
      const dia = (ult as any[] | null)?.[0]?.data;
      if (!dia) {
        toast('Essa dieta ainda não tem trato lançado.', { icon: 'ℹ️' });
        return;
      }
      const { data: linhas, error } = await applyFarmFilter(
        supabase
          .from('tratos')
          .select('lote_id, fornecido_kg, deposito_id, numero_trato')
          .eq('tenant_id', activeTenantId)
          .eq('dieta_id', dietaId)
          .eq('data', dia)
          .eq('numero_trato', numeroTrato)
          .not('lote_id', 'is', null)
      );
      if (error) {
        throw error;
      }
      const porLote = new Map<string, number>();
      let deposito = '';
      for (const t of (linhas as any[]) || []) {
        porLote.set(
          String(t.lote_id),
          (porLote.get(String(t.lote_id)) || 0) + Number(t.fornecido_kg || 0)
        );
        deposito = deposito || (t.deposito_id ? String(t.deposito_id) : '');
      }
      const ativos = lotes.filter((l) => porLote.has(String(l.id)) && (l.num_animais ?? 0) > 0);
      if (ativos.length === 0) {
        toast('Os lotes do último trato não estão mais ativos com animais.', { icon: 'ℹ️' });
        return;
      }
      setItems(
        ativos.map((l) => ({
          id: `${l.id}-${Date.now()}`,
          lote_id: String(l.id),
          animal_id: '',
          quantidade_kg: String(Math.round((porLote.get(String(l.id)) || 0) * 10) / 10),
          previsto_kg: previstoTexto(String(l.id)),
        }))
      );
      setMode('LOTE');
      if (!depositoId && deposito && depositos.some((d) => String(d.id) === deposito)) {
        setDepositoId(deposito);
      }
      toast.success(
        concordar(
          `Trato de ${dia.split('-').reverse().join('/')} repetido em ${ativos.length} lote(s): ajuste os kg se precisar.`
        )
      );
    } catch (err: any) {
      toast.error(err?.message || 'Não foi possível buscar o último trato.');
    } finally {
      setRepetindo(false);
    }
  };

  const handleFichaDoDia = () => {
    if (!dietaId) {
      toast.error('Escolha a dieta primeiro.');
      return;
    }
    const daDieta = lotes.filter(
      (l) => dietaPorLote[String(l.id)] === String(dietaId) && (l.num_animais ?? 0) > 0
    );
    if (daDieta.length === 0) {
      toast(
        'Nenhum lote usa essa dieta hoje. Lance um trato em um lote para ele passar a usá-la.',
        {
          icon: 'ℹ️',
        }
      );
      return;
    }
    setItems(
      daDieta.map((l) => {
        const previsto = previstoTexto(String(l.id));
        return {
          id: `${l.id}-${Date.now()}`,
          lote_id: String(l.id),
          animal_id: '',
          quantidade_kg: parseFloat(previsto) > 0 ? previsto : '',
          previsto_kg: previsto,
        };
      })
    );
    setMode('LOTE');
    toast.success(concordar(`Ficha do dia: ${daDieta.length} lote(s) com o previsto preenchido.`));
  };

  const handleFillAllSuggested = () => {
    setItems((prev) =>
      prev.map((item) => ({
        ...item,
        quantidade_kg: parseFloat(item.previsto_kg) > 0 ? item.previsto_kg : item.quantidade_kg,
      }))
    );
  };

  // ─── Stock breakdown for review ────────────────────────────────────────────
  const stockBreakdown = useMemo(() => {
    if (!selectedDieta || items.length === 0) {
      return [];
    }

    const ingredientes = selectedDieta.ingredientes || [];
    const totalProporcao = ingredientes.reduce(
      (s: number, c: any) => s + Number(c.quantidade || 0),
      0
    );
    if (totalProporcao <= 0) {
      return [];
    }

    const totalKg = items.reduce((s, i) => s + (parseFloat(i.quantidade_kg) || 0), 0);

    return ingredientes.map((comp: any) => {
      const pctNormalizado = Number(comp.quantidade || 0) / totalProporcao;
      const qtdBaixar = pctNormalizado * totalKg;
      const produto = produtos.find((p) => String(p.id) === String(comp.produto_id));
      const saldo = saldos[String(comp.produto_id)];
      const unidade = saldo?.unidade || produto?.unidade_medida || 'kg';
      // Sem saldo consultado ainda: cai no total do produto convertido p/ kg.
      const f = fatorKg(unidade);
      const saldoAtual: number | null = saldo
        ? saldo.saldoKg
        : f == null
          ? null
          : Number(produto?.estoque_atual || 0) * f;
      const semConversao = saldoAtual == null;
      const saldoApos = (saldoAtual ?? 0) - qtdBaixar;
      return {
        produtoId: String(comp.produto_id || ''),
        nome: comp.nome || produto?.nome || 'Ingrediente',
        qtdBaixar,
        saldoAtual: saldoAtual ?? 0,
        saldoApos,
        unidade,
        semConversao,
        aproximado: !!saldo?.aproximado,
        semVinculo: !comp.produto_id,
        insufficiente: !semConversao && saldoApos < 0,
      };
    });
  }, [selectedDieta, items, produtos, saldos]);

  const totalKg = useMemo(
    () => items.reduce((s, i) => s + (parseFloat(i.quantidade_kg) || 0), 0),
    [items]
  );
  const custoTotal = useMemo(() => {
    if (!selectedDieta?.custo_por_kg || selectedDeposito?.de_terceiros) {
      return 0;
    }
    return totalKg * Number(selectedDieta.custo_por_kg);
  }, [totalKg, selectedDieta, selectedDeposito]);

  const hasStockIssue = useMemo(
    () => stockBreakdown.some((b) => b.insufficiente),
    [stockBreakdown]
  );
  // Insumo sem produto vinculado ou em unidade sem conversão p/ kg: o servidor recusa.
  const hasIngredientIssue = useMemo(
    () => stockBreakdown.some((b) => b.semConversao || b.semVinculo),
    [stockBreakdown]
  );
  // Mesmo número de trato já lançado para o lote na data: avisa antes de baixar o estoque.
  const repetidos = useMemo(
    () =>
      mode !== 'LOTE' || ehSal
        ? []
        : items
            .map((i) => cocho?.lotes.find((c) => c.lote_id === String(i.lote_id)))
            .filter((c) => c && c.hoje.numeros.includes(numeroTrato))
            .map((c) => c!.nome),
    [items, cocho, numeroTrato, mode, ehSal]
  );
  const totalPrevisto = useMemo(
    () => items.reduce((t, i) => t + (parseFloat(i.previsto_kg) || 0), 0),
    [items]
  );

  // BOV-B-17: lote novo no confinamento sugere o passo de adaptação da dieta escolhida.
  const avisosAdaptacao =
    mode !== 'LOTE' || !selectedDieta || ehSal
      ? []
      : items.flatMap((i) => {
          const dia = diaDoCiclo(inicioPorLote[String(i.lote_id)], dataTrato);
          if (dia === null || planoPorLote[String(i.lote_id)]) {
            return [];
          }
          const nome = lotes.find((l) => String(l.id) === String(i.lote_id))?.nome ?? 'Lote';
          const passos = (selectedDieta as any).nutricao?.adaptacao ?? [];
          if (passos.length === 0) {
            return limites.diasAdaptacao !== null && dia <= limites.diasAdaptacao
              ? [`${nome}: dia ${dia} de confinamento. Planeje a adaptação antes da dieta final.`]
              : [];
          }
          const passo = cronogramaAdaptacao(passos, dietaId).find(
            (c) => dia >= c.do_dia && (c.ate_dia === null || dia <= c.ate_dia)
          );
          if (!passo || passo.dieta_id === dietaId) {
            return [];
          }
          const sugerida = dietas.find((d) => String(d.id) === passo.dieta_id)?.nome ?? 'do passo';
          return [`${nome}: dia ${dia} de adaptação, o cronograma sugere a dieta "${sugerida}".`];
        });

  const dietaSemIngredientes = !!selectedDieta && stockBreakdown.length === 0 && items.length > 0;

  // ─── Stepper validation ────────────────────────────────────────────────────
  const validateStep = (step: Etapa): string | null => {
    if (step === 0) {
      if (!ehSal && numeroTrato > tratosNoDia) {
        return 'O número do trato não pode passar do total de tratos do dia.';
      }
      if (!dataTrato) {
        return 'A data do trato é obrigatória.';
      }
      if (dataTrato > hojeLocal()) {
        return 'A data do trato não pode estar no futuro.';
      }
      if (!dietaId) {
        return 'Selecione a dieta fornecida.';
      }
      if (!depositoId) {
        return 'Selecione o depósito de origem.';
      }
      if (selectedDieta && dietaBloqueadaNaData(selectedDieta, dataTrato)) {
        return `A dieta "${selectedDieta.nome}" só pode ser usada a partir de ${fmtDataBR(selectedDieta.data_vigencia)} (vigência bloqueante).`;
      }
      if (selectedDieta && (selectedDieta.ingredientes || []).length === 0) {
        return `A dieta "${selectedDieta.nome}" não tem ingredientes: não há o que baixar do estoque. Edite a dieta antes de lançar o trato.`;
      }
    }
    if (step === 1) {
      if (items.length === 0) {
        return 'Adicione pelo menos um lote/animal.';
      }
      const incomplete = items.some(
        (i) =>
          (mode === 'LOTE' ? !i.lote_id : !i.animal_id) ||
          !i.quantidade_kg ||
          parseFloat(i.quantidade_kg) <= 0
      );
      if (incomplete) {
        return 'Preencha lote e quantidade em todas as linhas.';
      }
      const chaves = items.map((i) => (mode === 'LOTE' ? i.lote_id : i.animal_id));
      if (new Set(chaves).size !== chaves.length) {
        return mode === 'LOTE'
          ? 'Há lote repetido na planilha. Some as quantidades em uma única linha.'
          : 'Há animal repetido na planilha.';
      }
      if (mode === 'LOTE') {
        const vazio = items.find((i) => {
          const l = lotes.find((x) => String(x.id) === String(i.lote_id));
          return l && !l.num_animais;
        });
        if (vazio) {
          const l = lotes.find((x) => String(x.id) === String(vazio.lote_id));
          return `O lote "${l?.nome}" não tem animais ativos nem em quarentena. Remova a linha ou aloque animais antes do trato.`;
        }
      }
    }
    return null;
  };

  const handleNext = () => {
    const err = validateStep(etapa);
    if (err) {
      setStepError(err);
      return;
    }
    setStepError(null);
    setEtapa((s) => Math.min(s + 1, 2) as Etapa);
  };

  const handlePrev = () => {
    setStepError(null);
    setEtapa((s) => Math.max(s - 1, 0) as Etapa);
  };

  // ─── Submit ────────────────────────────────────────────────────────────────
  const handleSubmit = async (e?: React.FormEvent) => {
    e?.preventDefault();

    // Trava de reentrada: setLoading é assíncrono; sem a ref, dois cliques rápidos
    // enviavam o trato duas vezes (e baixavam o estoque duas vezes).
    if (submittingRef.current) {
      return;
    }

    if (hasStockIssue) {
      toast.error('Saldo insuficiente em um ou mais ingredientes. Revise as quantidades.');
      return;
    }
    if (hasIngredientIssue || dietaSemIngredientes) {
      toast.error(
        'A dieta tem ingrediente sem produto vinculado ou em unidade sem conversão para kg. Corrija a dieta/produto.'
      );
      return;
    }
    if (exigirMotivoRepetido && repetidos.length > 0 && !motivoRepeticao.trim()) {
      toast.error('Informe o motivo para repetir o trato.');
      return;
    }
    if (loadingSaldos) {
      toast('Aguarde a conferência do saldo de estoque.', { icon: '⏳' });
      return;
    }

    submittingRef.current = true;
    setLoading(true);
    try {
      const ingredientes = selectedDieta?.ingredientes || [];
      const totalProporcao = ingredientes.reduce(
        (s: number, c: any) => s + Number(c.quantidade || 0),
        0
      );

      const payloads = items
        .filter(
          (i) => (mode === 'LOTE' ? i.lote_id : i.animal_id) && parseFloat(i.quantidade_kg) > 0
        )
        .map((item) => {
          const insumos = ingredientes.map((comp: any) => {
            const pctNorm = totalProporcao > 0 ? Number(comp.quantidade) / totalProporcao : 0;
            const qtdInsumo = pctNorm * parseFloat(item.quantidade_kg);
            return {
              produto_id: comp.produto_id,
              quantidade: isNaN(qtdInsumo) ? 0 : qtdInsumo,
              deposito_id:
                depositoPorInsumo[String(comp.produto_id)] ||
                depositoId ||
                ultimoDeposito[String(comp.produto_id)] ||
                comp.deposito_id ||
                null,
              custo_medio: comp.custo_medio || 0,
            };
          });

          return {
            lote_id: mode === 'LOTE' ? item.lote_id : null,
            animal_id: mode === 'ANIMAL' ? item.animal_id : null,
            dieta_id: dietaId,
            data_trato: dataTrato,
            deposito_id: depositoId,
            observacoes: observacoes || 'Lançamento via Planilha de Trato',
            // Sal mineral é de consumo livre: não tem número de trato.
            numero_trato: ehSal ? null : numeroTrato,
            tratos_no_dia: ehSal ? null : tratosNoDia,
            horario: horario || null,
            ...(motivoRepeticao.trim() ? { motivo_repeticao: motivoRepeticao.trim() } : {}),
            previsto_kg:
              mode === 'LOTE' && parseFloat(item.previsto_kg) > 0
                ? parseFloat(item.previsto_kg)
                : null,
            insumos,
          };
        });

      if (payloads.length === 0) {
        throw new Error('Nenhum lote preenchido corretamente.');
      }
      // BOV-B-16: fora de ±30% do previsto, só segue com confirmação (vale também para o trato guardado sem rede).
      const desviados = payloads.map(desvioDoPrevisto).filter((d): d is number => d !== null);
      // Matéria seca acima do que o animal come: com sinal o servidor pergunta; sem sinal só esta tela pode perguntar.
      const msDe = (p: (typeof payloads)[number]) => {
        const lote = lotes.find((l) => String(l.id) === String(p.lote_id));
        const animal = animais.find((a) => String(a.id) === String(p.animal_id));
        return materiaSecaExcessiva({
          kg: p.insumos.reduce((t: number, i: { quantidade: number }) => t + i.quantidade, 0),
          percentualMs: selectedDieta?.percentual_ms,
          cabecas: p.lote_id ? lote?.num_animais : 1,
          pesoMedio: p.lote_id ? lote?.peso_medio : animal?.peso_atual,
        });
      };
      const excessos = payloads.map(msDe).filter((d): d is number => d !== null);
      if (desviados.length > 0 || excessos.length > 0) {
        const maior = desviados.reduce((a, b) => (Math.abs(b) > Math.abs(a) ? b : a), 0);
        const motivos = [
          ...(desviados.length > 0
            ? [
                `${desviados.length} ${desviados.length === 1 ? 'linha' : 'linhas'} com mais de 30% de diferença do previsto (maior: ${maior > 0 ? '+' : ''}${Math.round(maior * 100)}%).`,
              ]
            : []),
          ...(excessos.length > 0
            ? [
                `${excessos.length} ${excessos.length === 1 ? 'linha' : 'linhas'} com matéria seca acima de 3,5% do peso vivo (maior: ${decimal(Math.max(...excessos), 1)}%).`,
              ]
            : []),
        ];
        const ok = await confirm({
          title: desviados.length > 0 ? 'Trato fora do previsto' : 'Trato fora do esperado',
          description: concordar(`${motivos.join(' ')} Confira os quilos; lançar assim mesmo?`),
          confirmText: 'Lançar mesmo assim',
        });
        if (!ok) {
          return;
        }
      }
      await onSubmit(
        payloads.map((p) => ({
          ...p,
          ...(desvioDoPrevisto(p) === null ? {} : { confirmar_desvio: true }),
          ...(msDe(p) === null ? {} : { confirmar_ms: true }),
        }))
      );
    } catch (err: any) {
      // Erros do servidor já são exibidos por quem recebeu o onSubmit; aqui só
      // as validações locais (ex.: nenhum lote preenchido).
      if (err?.message === 'Nenhum lote preenchido corretamente.') {
        toast.error(err.message);
      }
    } finally {
      // eslint-disable-next-line require-atomic-updates -- trava anti-duplo-envio: reset deliberado ao fim do await
      submittingRef.current = false;
      setLoading(false);
    }
  };

  // ─── Render ──────────────────────────────────────────────────────────────
  const etapaCompleta = (e: Etapa) => validateStep(e) === null;

  const avisoRepetido =
    repetidos.length > 0 ? (
      <div
        role="alert"
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: '8px',
          padding: '10px 14px',
          background: '#fffbeb',
          border: '1px solid #fde68a',
          borderRadius: '8px',
          fontSize: '13px',
          color: '#92400e',
        }}
      >
        <AlertTriangle size={14} style={{ flexShrink: 0 }} />
        <span>
          O trato {numeroTrato} de {fmtDataBR(dataTrato)} já foi lançado para{' '}
          <strong>{repetidos.join(', ')}</strong>. Se este é outro trato, mude o número na etapa 1;
          se continuar, os dois ficam valendo.
        </span>
      </div>
    ) : null;

  return (
    <SidePanel
      size="xlarge"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Planilha de Trato (Nutrição)"
      subtitle="Lance o consumo de trato para múltiplos lotes de uma vez."
      icon={Wheat}
      loading={loading}
      submitLabel="Lançar Trato e Baixar Estoque"
      submitDisabled={etapa < 2}
    >
      <div style={{ display: 'flex', gap: '24px' }}>
        {/* ── Stepper Lateral ─────────────────────────────────────────────── */}
        <div
          style={{
            width: '220px',
            flexShrink: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: '8px',
          }}
        >
          {ETAPAS.map((et, idx) => {
            const isActive = etapa === idx;
            const isCompleted = etapaCompleta(idx as Etapa);
            const Icon = et.icon;
            return (
              <button
                key={et.id}
                type="button"
                onClick={() => {
                  let canGo = true;
                  for (let i = 0; i < idx; i++) {
                    if (!etapaCompleta(i as Etapa)) {
                      canGo = false;
                    }
                  }
                  if (canGo) {
                    setStepError(null);
                    setEtapa(idx as Etapa);
                  }
                }}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                  padding: '12px',
                  borderRadius: '12px',
                  border: 'none',
                  background: isActive ? 'hsl(217 91% 50% / 0.15)' : 'transparent',
                  color: isActive ? 'hsl(217 91% 50%)' : 'hsl(var(--text-secondary))',
                  cursor: 'pointer',
                  textAlign: 'left',
                  fontWeight: isActive ? 700 : 500,
                  transition: 'all 0.2s',
                  boxShadow: isActive ? 'inset 3px 0 0 hsl(217 91% 50%)' : 'none',
                }}
              >
                <div
                  style={{
                    width: '32px',
                    height: '32px',
                    borderRadius: '8px',
                    background: isCompleted
                      ? 'hsl(217 91% 50%)'
                      : isActive
                        ? 'hsl(217 91% 50% / 0.3)'
                        : 'hsl(var(--bg-main))',
                    color: isCompleted
                      ? '#fff'
                      : isActive
                        ? 'hsl(217 91% 50%)'
                        : 'hsl(var(--text-muted))',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  {isCompleted ? <CheckCircle2 size={16} /> : <Icon size={16} />}
                </div>
                <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column' }}>
                  <span style={{ fontSize: '13px' }}>{et.nome}</span>
                  {isActive && (
                    <span
                      style={{
                        fontSize: '10px',
                        opacity: 0.8,
                        marginTop: '2px',
                        lineHeight: '1.2',
                      }}
                    >
                      {et.descricao}
                    </span>
                  )}
                </div>
                {isActive && <ChevronRight size={16} opacity={0.5} />}
              </button>
            );
          })}
        </div>

        {/* ── Conteúdo da Etapa ───────────────────────────────────────────── */}
        <div
          style={{
            flex: 1,
            minWidth: 0,
            background: 'hsl(var(--bg-card))',
            border: '1px solid hsl(var(--border))',
            borderRadius: '16px',
            padding: '24px',
          }}
        >
          {/* Cabeçalho da etapa */}
          <div
            style={{
              marginBottom: '24px',
              paddingBottom: '16px',
              borderBottom: '1px solid hsl(var(--border))',
            }}
          >
            <h3
              style={{
                margin: '0 0 4px 0',
                fontSize: '18px',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
              }}
            >
              {ETAPAS[etapa].nome}
            </h3>
            <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
              {ETAPAS[etapa].descricao}
            </p>
          </div>

          {/* Alerta de validação */}
          <AnimatePresence>
            {stepError && (
              <motion.div
                initial={{ opacity: 0, height: 0 }}
                animate={{ opacity: 1, height: 'auto' }}
                exit={{ opacity: 0, height: 0 }}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  marginBottom: '16px',
                  padding: '10px 14px',
                  background: '#fef2f2',
                  border: '1px solid #fecaca',
                  borderRadius: '8px',
                  color: '#b91c1c',
                  fontSize: '13px',
                  fontWeight: 600,
                  overflow: 'hidden',
                }}
              >
                <AlertTriangle size={14} /> {stepError}
              </motion.div>
            )}
          </AnimatePresence>

          {/* ── ETAPA 1: Dados do Trato ─────────────────────────────────── */}
          {etapa === 0 && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <div className={`tauze-input-grid ${mode === 'LOTE' ? 'grid-col-4' : 'grid-col-3'}`}>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Wheat size={14} /> Data do Trato
                  </label>
                  <DateInput
                    className="tauze-input"
                    value={dataTrato}
                    onChange={(e) => setDataTrato(e.target.value)}
                    required
                  />
                </div>
                {mode === 'LOTE' && (
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Layers size={14} /> Lote (traz a dieta vigente)
                    </label>
                    <SearchableSelect
                      value=""
                      onChange={(val: any) => handleEscolherLotePasso1(String(val))}
                      options={lotes
                        .filter((l) => (l.num_animais ?? 0) > 0)
                        .map((l) => ({ value: String(l.id), label: l.nome }))}
                      placeholder="Escolha o lote (opcional)..."
                    />
                    {items.some((i) => i.lote_id) && (
                      <div style={{ fontSize: '11px', marginTop: '6px', opacity: 0.8 }}>
                        Lotes no trato:{' '}
                        {items
                          .map((i) => lotes.find((l) => String(l.id) === String(i.lote_id))?.nome)
                          .filter(Boolean)
                          .join(', ')}
                      </div>
                    )}
                  </div>
                )}
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Layers size={14} /> Dieta Fornecida
                  </label>
                  <SearchableSelect
                    value={dietaId}
                    onChange={(val: any) => setDietaId(val)}
                    options={dietas.map((d) => ({
                      value: d.id,
                      label: dietaBloqueadaNaData(d, dataTrato)
                        ? `${d.nome} (indisponível antes de ${fmtDataBR(d.data_vigencia)})`
                        : d.nome,
                    }))}
                    placeholder="Selecione a Dieta..."
                  />
                  {avisosPlano.length > 0 && (
                    <div
                      role="status"
                      className="tauze-hint"
                      style={{ marginTop: 6, color: '#b45309' }}
                    >
                      {avisosPlano.join(' ')}
                    </div>
                  )}
                  {selectedDieta && (
                    <div
                      style={{ display: 'flex', gap: '6px', marginTop: '6px', flexWrap: 'wrap' }}
                    >
                      <span
                        style={{
                          fontSize: '10px',
                          fontWeight: 700,
                          padding: '2px 8px',
                          borderRadius: '20px',
                          background: 'hsl(217 91% 50% / 0.12)',
                          color: 'hsl(217 91% 50%)',
                        }}
                      >
                        {selectedDieta.tipo}
                      </span>
                      {selectedDieta.custo_por_kg && (
                        <span
                          style={{
                            fontSize: '10px',
                            fontWeight: 700,
                            padding: '2px 8px',
                            borderRadius: '20px',
                            background: 'hsl(161 64% 39% / 0.12)',
                            color: 'hsl(161 64% 39%)',
                          }}
                        >
                          R$ {decimal(selectedDieta.custo_por_kg, 2)}/kg
                        </span>
                      )}
                      {selectedDieta.consumo_esperado && (
                        <span
                          style={{
                            fontSize: '10px',
                            fontWeight: 700,
                            padding: '2px 8px',
                            borderRadius: '20px',
                            background: 'hsl(38 92% 50% / 0.12)',
                            color: 'hsl(38 92% 40%)',
                          }}
                        >
                          {`${quantia(selectedDieta.consumo_esperado)} ${rotuloConsumo(selectedDieta)}`}
                        </span>
                      )}
                    </div>
                  )}
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Package size={14} /> Depósito de Origem (Baixa de Estoque)
                  </label>
                  <SearchableSelect
                    value={depositoId}
                    onChange={(val: any) => setDepositoId(val)}
                    options={depositos.map((d) => ({
                      value: d.id,
                      label: d.de_terceiros
                        ? `${d.nome} (de terceiros: ${d.proprietario_nome || 'outro dono'})`
                        : d.nome,
                    }))}
                    placeholder="Buscar depósito..."
                  />
                  {selectedDeposito && (
                    <span
                      style={{
                        fontSize: '10px',
                        color: selectedDeposito.de_terceiros ? '#b45309' : 'hsl(var(--text-muted))',
                        marginTop: '4px',
                        display: 'block',
                      }}
                    >
                      {selectedDeposito.de_terceiros
                        ? `Atenção: este insumo é de ${selectedDeposito.proprietario_nome || 'outro dono'}. A baixa sai do estoque dele e o trato não entra no custo dos animais.`
                        : 'Os ingredientes saem deste depósito, e o custo do trato vai para os animais do lote.'}
                    </span>
                  )}
                </div>
              </div>

              <div className="tauze-input-grid grid-col-3">
                {!ehSal && (
                  <>
                    <div className="tauze-field-group">
                      <label className="tauze-label" htmlFor="trato-numero">
                        Trato nº
                      </label>
                      <select
                        id="trato-numero"
                        className="tauze-input"
                        value={numeroTrato}
                        onChange={(e) => {
                          numeracaoManual.current = true;
                          const n = Number(e.target.value);
                          setNumeroTrato(n);
                          setTratosNoDia((t) => Math.max(t, n));
                        }}
                      >
                        {[1, 2, 3, 4, 5, 6].map((n) => (
                          <option key={n} value={n}>
                            {n}º trato
                          </option>
                        ))}
                      </select>
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label" htmlFor="tratos-no-dia">
                        Tratos por dia
                      </label>
                      <select
                        id="tratos-no-dia"
                        className="tauze-input"
                        value={tratosNoDia}
                        onChange={(e) => {
                          numeracaoManual.current = true;
                          setTratosNoDia(Number(e.target.value));
                        }}
                      >
                        {[1, 2, 3, 4, 5, 6].map((n) => (
                          <option key={n} value={n} disabled={n < numeroTrato}>
                            {n}
                          </option>
                        ))}
                      </select>
                    </div>
                  </>
                )}
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="trato-horario">
                    Horário
                  </label>
                  <input
                    id="trato-horario"
                    type="time"
                    className="tauze-input"
                    value={horario}
                    onChange={(e) => setHorario(e.target.value)}
                  />
                </div>
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <FileText size={14} /> Observações (opcional)
                </label>
                <textarea
                  className="tauze-input tauze-textarea"
                  rows={2}
                  placeholder="Ex: Troca de dieta por orientação veterinária, animais com baixo consumo voluntário..."
                  value={observacoes}
                  onChange={(e) => setObservacoes(e.target.value)}
                  style={{ resize: 'vertical', minHeight: '64px', lineHeight: '1.5' }}
                />
              </div>
            </div>
          )}

          {/* ── ETAPA 2: Distribuição por Lote ──────────────────────────── */}
          {etapa === 1 && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
            >
              {/* Controles */}
              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  flexWrap: 'wrap',
                  gap: '12px',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    gap: '4px',
                    background: 'hsl(var(--bg-main))',
                    padding: '4px',
                    borderRadius: '8px',
                  }}
                >
                  {(['LOTE', 'ANIMAL'] as const).map((m) => (
                    <button
                      key={m}
                      type="button"
                      onClick={async () => {
                        if (m === mode) {
                          return;
                        }
                        if (items.length > 0) {
                          const isConfirmed = await confirm({
                            title: 'Atenção',
                            description:
                              'Ao trocar o modo, os itens adicionados serão removidos. Continuar?',
                            confirmText: 'Sim, continuar',
                            cancelText: 'Cancelar',
                            variant: 'danger',
                          });
                          if (!isConfirmed) {
                            return;
                          }
                        }
                        setMode(m);
                        setItems([]);
                      }}
                      style={{
                        padding: '6px 12px',
                        fontSize: '12px',
                        borderRadius: '6px',
                        border: 'none',
                        background: mode === m ? '#fff' : 'transparent',
                        color: mode === m ? '#000' : 'hsl(var(--text-muted))',
                        fontWeight: mode === m ? 600 : 400,
                        boxShadow: mode === m ? '0 1px 3px rgba(0,0,0,0.1)' : 'none',
                        cursor: 'pointer',
                      }}
                    >
                      {m === 'LOTE' ? 'Por Lote / Curral' : 'Por Animal Individual'}
                    </button>
                  ))}
                </div>

                <div style={{ display: 'flex', gap: '8px' }}>
                  {mode === 'LOTE' && totalPrevisto > 0 && (
                    <button
                      type="button"
                      className="glass-btn secondary"
                      style={{
                        fontSize: '11px',
                        padding: '6px 12px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '6px',
                      }}
                      onClick={handleFillAllSuggested}
                    >
                      <Download size={13} /> Usar o previsto
                    </button>
                  )}
                  {mode === 'LOTE' && dietaId && (
                    <>
                      <button
                        type="button"
                        className="glass-btn secondary"
                        style={{ fontSize: '11px', padding: '6px 12px' }}
                        onClick={handleFichaDoDia}
                        title="Lotes que usam esta dieta, com o previsto já preenchido"
                      >
                        Ficha do dia
                      </button>
                      <button
                        type="button"
                        className="glass-btn secondary"
                        style={{ fontSize: '11px', padding: '6px 12px' }}
                        onClick={handleRepetirUltimoTrato}
                        disabled={repetindo}
                        title="Mesmos lotes e kg do último trato desta dieta"
                      >
                        {repetindo ? 'Buscando…' : 'Repetir último trato'}
                      </button>
                    </>
                  )}
                  {mode === 'LOTE' && (
                    <button
                      type="button"
                      className="glass-btn secondary"
                      style={{
                        fontSize: '11px',
                        padding: '6px 12px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '6px',
                      }}
                      onClick={handleLoadAllLotes}
                      disabled={loadingLotes}
                    >
                      {loadingLotes ? (
                        <Loader2 size={13} className="spin" />
                      ) : (
                        <ListChecks size={13} />
                      )}
                      Carregar Todos os Lotes
                    </button>
                  )}
                  <button
                    type="button"
                    className="secondary-btn"
                    style={{ fontSize: '11px', padding: '6px 12px' }}
                    onClick={handleAddItem}
                  >
                    <Plus size={14} /> Adicionar Linha
                  </button>
                </div>
              </div>

              {/* Tabela */}
              <div
                style={{
                  overflowX: 'auto',
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '12px',
                }}
              >
                <table className="tabela-quadro" style={{ minWidth: '500px' }}>
                  <thead>
                    <tr style={{ background: 'hsl(var(--bg-main))' }}>
                      <th
                        style={{
                          padding: '10px 12px',
                          textAlign: 'left',
                          fontSize: '11px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        {mode === 'LOTE' ? 'Lote / Curral' : 'Animal'}
                      </th>
                      {mode === 'LOTE' && (
                        <th
                          style={{
                            padding: '10px 12px',
                            textAlign: 'center',
                            fontSize: '11px',
                            fontWeight: 700,
                            color: 'hsl(var(--text-muted))',
                            width: '90px',
                          }}
                        >
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'center',
                              gap: '4px',
                            }}
                          >
                            <Users size={12} /> Cabeças
                          </div>
                        </th>
                      )}
                      {mode === 'LOTE' && (
                        <th
                          style={{
                            padding: '10px 12px',
                            textAlign: 'center',
                            fontSize: '11px',
                            fontWeight: 700,
                            color: 'hsl(217 91% 50%)',
                            width: '110px',
                          }}
                        >
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'center',
                              gap: '4px',
                            }}
                          >
                            <Scale size={12} /> Previsto (kg)
                          </div>
                        </th>
                      )}
                      <th
                        style={{
                          padding: '10px 12px',
                          textAlign: 'center',
                          fontSize: '11px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-muted))',
                          width: '140px',
                        }}
                      >
                        Fornecido (kg)
                      </th>
                      {mode === 'LOTE' && (
                        <th
                          style={{
                            padding: '10px 12px',
                            textAlign: 'center',
                            fontSize: '11px',
                            fontWeight: 700,
                            color: 'hsl(var(--text-muted))',
                            width: '90px',
                          }}
                        >
                          Variação
                        </th>
                      )}
                      <th style={{ padding: '10px 12px', width: '40px' }} />
                    </tr>
                  </thead>
                  <tbody>
                    {items.map((item) => {
                      const loteData = lotes.find((l) => String(l.id) === String(item.lote_id));
                      const realizado = parseFloat(item.quantidade_kg) || 0;
                      const sugerido = parseFloat(item.previsto_kg) || null;
                      const origem = item.previsto_manual ? null : previstoDoLote(item.lote_id);
                      const variacao =
                        sugerido && sugerido > 0 ? ((realizado - sugerido) / sugerido) * 100 : null;
                      const efic = eficienciaTrato(realizado, sugerido);
                      const variacaoAlta = efic !== null && !eficienciaNoAlvo(efic);

                      return (
                        <tr key={item.id} style={{ borderTop: '1px solid hsl(var(--border))' }}>
                          <td style={{ padding: '8px 12px' }}>
                            {mode === 'LOTE' ? (
                              <SearchableSelect
                                value={item.lote_id}
                                onChange={(val: any) => updateItem(item.id, 'lote_id', val)}
                                options={lotes.map((l) => ({ value: l.id, label: l.nome }))}
                                placeholder="Selecione o lote..."
                                height="36px"
                              />
                            ) : (
                              <SearchableSelect
                                value={item.animal_id}
                                onChange={(val: any) => updateItem(item.id, 'animal_id', val)}
                                options={animais.map((a) => ({
                                  value: a.id,
                                  label:
                                    `Brinco: ${a.brinco}${a.brinco_eletronico ? ` (E: ${a.brinco_eletronico})` : ''} — ${a.raca || ''} ${a.categoria || ''}`.trim(),
                                }))}
                                placeholder="Busque por brinco, raça..."
                                height="36px"
                              />
                            )}
                          </td>
                          {mode === 'LOTE' && (
                            <td
                              style={{
                                padding: '8px 12px',
                                textAlign: 'center',
                                fontSize: '12px',
                                fontWeight: 700,
                                color: 'hsl(var(--text-muted))',
                              }}
                            >
                              {loteData?.num_animais ?? '—'}
                            </td>
                          )}
                          {mode === 'LOTE' && (
                            <td
                              style={{
                                padding: '8px 12px',
                                textAlign: 'center',
                                fontSize: '12px',
                                fontWeight: 700,
                                color: 'hsl(217 91% 50%)',
                              }}
                            >
                              <CampoNumero
                                min="0"
                                aria-label="Previsto (kg)"
                                className="tauze-input"
                                style={{ height: '36px', textAlign: 'center' }}
                                value={item.previsto_kg}
                                onChange={(e) => updateItem(item.id, 'previsto_kg', e.target.value)}
                                placeholder="0.0"
                              />
                              {origem && (
                                <span
                                  style={{
                                    fontSize: '11px',
                                    fontWeight: 500,
                                    color: 'hsl(var(--text-muted))',
                                  }}
                                >
                                  {origem.origem === 'cocho' ? 'pelo cocho' : 'pela dieta'}
                                  {origem.ajustePct !== 0
                                    ? ` (${origem.ajustePct > 0 ? '+' : ''}${String(origem.ajustePct).replace('.', ',')}%)`
                                    : ''}
                                </span>
                              )}
                            </td>
                          )}
                          <td style={{ padding: '8px 12px' }}>
                            <CampoNumero
                              min="0"
                              aria-label="Fornecido (kg)"
                              className="tauze-input"
                              style={{ height: '36px', textAlign: 'center' }}
                              value={item.quantidade_kg}
                              onChange={(e) => updateItem(item.id, 'quantidade_kg', e.target.value)}
                              placeholder="0.0"
                            />
                          </td>
                          {mode === 'LOTE' && (
                            <td style={{ padding: '8px 12px', textAlign: 'center' }}>
                              {variacao !== null && realizado > 0 ? (
                                <span
                                  style={{
                                    display: 'inline-flex',
                                    alignItems: 'center',
                                    gap: '3px',
                                    fontSize: '11px',
                                    fontWeight: 800,
                                    padding: '2px 8px',
                                    borderRadius: '20px',
                                    background: variacaoAlta ? '#fef2f2' : '#f0fdf4',
                                    color: variacaoAlta ? '#b91c1c' : '#15803d',
                                  }}
                                >
                                  {variacao > 0 ? (
                                    <TrendingUp size={11} />
                                  ) : variacao < 0 ? (
                                    <TrendingDown size={11} />
                                  ) : (
                                    <Minus size={11} />
                                  )}
                                  {variacao > 0 ? '+' : ''}
                                  {variacao.toFixed(0)}%
                                </span>
                              ) : (
                                '—'
                              )}
                            </td>
                          )}
                          <td style={{ padding: '8px 12px', textAlign: 'center' }}>
                            <button
                              type="button"
                              onClick={() => handleRemoveItem(item.id)}
                              style={{
                                background: 'none',
                                border: 'none',
                                color: '#ef4444',
                                cursor: 'pointer',
                              }}
                            >
                              <Trash2 size={16} />
                            </button>
                          </td>
                        </tr>
                      );
                    })}
                    {items.length === 0 && (
                      <tr>
                        <td colSpan={7} style={{ padding: '32px', textAlign: 'center' }}>
                          <div
                            style={{
                              display: 'flex',
                              flexDirection: 'column',
                              alignItems: 'center',
                              gap: '8px',
                              color: 'hsl(var(--text-muted))',
                            }}
                          >
                            <Wheat size={28} opacity={0.4} />
                            <span style={{ fontSize: '13px', fontWeight: 600 }}>
                              {mode === 'LOTE'
                                ? 'Nenhum lote adicionado'
                                : 'Nenhum animal adicionado'}
                            </span>
                            <span style={{ fontSize: '12px' }}>
                              {mode === 'LOTE'
                                ? 'Clique em "Carregar Todos os Lotes" ou "Adicionar Linha"'
                                : 'Clique em "Adicionar Linha" e busque o animal por brinco ou raça'}
                            </span>
                          </div>
                        </td>
                      </tr>
                    )}
                  </tbody>
                  {items.length > 0 && (
                    <tfoot>
                      <tr
                        style={{
                          borderTop: '2px solid hsl(var(--border))',
                          background: 'hsl(var(--bg-main))',
                        }}
                      >
                        <td
                          colSpan={mode === 'LOTE' ? 2 : 1}
                          style={{
                            padding: '10px 12px',
                            fontSize: '12px',
                            fontWeight: 800,
                            color: 'hsl(var(--text-muted))',
                          }}
                        >
                          TOTAL ({items.length}{' '}
                          {mode === 'LOTE'
                            ? items.length === 1
                              ? 'lote'
                              : 'lotes'
                            : items.length === 1
                              ? 'animal'
                              : 'animais'}
                          )
                        </td>
                        {mode === 'LOTE' && (
                          <td
                            style={{
                              padding: '10px 12px',
                              textAlign: 'center',
                              fontSize: '13px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                            }}
                          >
                            {totalPrevisto > 0 ? fmtKg(totalPrevisto) : '—'}
                          </td>
                        )}
                        <td
                          style={{
                            padding: '10px 12px',
                            textAlign: 'center',
                            fontSize: '14px',
                            fontWeight: 900,
                            color: 'hsl(var(--text-main))',
                          }}
                        >
                          {fmtKg(totalKg)}
                        </td>
                        {mode === 'LOTE' && <td />}
                        <td />
                      </tr>
                    </tfoot>
                  )}
                </table>
              </div>

              {avisoRepetido}

              {/* Custo estimado */}
              {totalKg > 0 && selectedDieta?.custo_por_kg && !selectedDeposito?.de_terceiros && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    padding: '10px 14px',
                    background: 'hsl(161 64% 39% / 0.08)',
                    border: '1px solid hsl(161 64% 39% / 0.25)',
                    borderRadius: '8px',
                    fontSize: '13px',
                    fontWeight: 700,
                    color: 'hsl(161 64% 35%)',
                  }}
                >
                  <Info size={14} />
                  Custo estimado deste trato: <strong>{fmtBrl(custoTotal)}</strong>
                  &nbsp;&mdash;&nbsp;{fmtKg(totalKg)} × R$ {decimal(selectedDieta.custo_por_kg, 2)}
                  /kg &nbsp;(custo da formulação; o custo lançado usa o custo médio do estoque na
                  data do trato)
                </div>
              )}
            </div>
          )}

          {/* ── ETAPA 3: Revisão & Confirmação ──────────────────────────── */}
          {etapa === 2 && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              {/* KPIs de resumo */}
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: '12px' }}>
                {[
                  {
                    label: mode === 'LOTE' ? 'Lotes Impactados' : 'Animais Tratados',
                    value: items.length,
                    color: 'hsl(217 91% 50%)',
                  },
                  { label: 'Total Tratado', value: fmtKg(totalKg), color: 'hsl(var(--text-main))' },
                  { label: 'Custo Estimado', value: fmtBrl(custoTotal), color: 'hsl(161 64% 35%)' },
                ].map((kpi, i) => (
                  <div
                    key={i}
                    style={{
                      padding: '14px',
                      background: 'hsl(var(--bg-main))',
                      border: '1px solid hsl(var(--border))',
                      borderRadius: '10px',
                      textAlign: 'center',
                    }}
                  >
                    <div
                      style={{
                        fontSize: '11px',
                        fontWeight: 700,
                        color: 'hsl(var(--text-muted))',
                        marginBottom: '4px',
                      }}
                    >
                      {kpi.label}
                    </div>
                    <div style={{ fontSize: '18px', fontWeight: 900, color: kpi.color }}>
                      {kpi.value}
                    </div>
                  </div>
                ))}
              </div>

              {avisoRepetido}
              {exigirMotivoRepetido && (
                <label className="tauze-label">
                  Motivo para repetir o trato{repetidos.length > 0 ? ' (obrigatório)' : ''}
                  <input
                    className="tauze-input"
                    maxLength={300}
                    value={motivoRepeticao}
                    onChange={(e) => setMotivoRepeticao(e.target.value)}
                  />
                </label>
              )}
              {avisosAdaptacao.length > 0 && (
                <ul
                  role="alert"
                  style={{ margin: 0, paddingLeft: 18, color: '#b45309', fontSize: 13 }}
                >
                  {avisosAdaptacao.map((a) => (
                    <li key={a}>{a}</li>
                  ))}
                </ul>
              )}

              {/* Alerta de saldo insuficiente */}
              {hasStockIssue && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: '12px',
                    padding: '14px',
                    background: '#fef2f2',
                    border: '1.5px solid #fecaca',
                    borderRadius: '10px',
                  }}
                >
                  <AlertTriangle
                    size={18}
                    color="#b91c1c"
                    style={{ flexShrink: 0, marginTop: '1px' }}
                  />
                  <div>
                    <div
                      style={{
                        fontWeight: 800,
                        color: '#b91c1c',
                        fontSize: '13px',
                        marginBottom: '4px',
                      }}
                    >
                      Saldo Insuficiente — Operação Bloqueada
                    </div>
                    <div style={{ fontSize: '12px', color: '#991b1b' }}>
                      Um ou mais ingredientes não têm saldo suficiente no depósito selecionado.
                      Ajuste as quantidades ou selecione outro depósito.
                    </div>
                  </div>
                </div>
              )}

              {(hasIngredientIssue || dietaSemIngredientes) && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: '12px',
                    padding: '14px',
                    background: '#fef2f2',
                    border: '1.5px solid #fecaca',
                    borderRadius: '10px',
                  }}
                >
                  <AlertTriangle
                    size={18}
                    color="#b91c1c"
                    style={{ flexShrink: 0, marginTop: '1px' }}
                  />
                  <div>
                    <div
                      style={{
                        fontWeight: 800,
                        color: '#b91c1c',
                        fontSize: '13px',
                        marginBottom: '4px',
                      }}
                    >
                      Dieta não pode baixar estoque — Operação Bloqueada
                    </div>
                    <div style={{ fontSize: '12px', color: '#991b1b' }}>
                      {dietaSemIngredientes
                        ? 'A dieta não possui ingredientes com quantidade informada.'
                        : 'Há ingrediente sem produto vinculado ou cuja unidade de estoque não converte para kg (use kg, g ou t). Corrija o cadastro da dieta ou do produto.'}
                    </div>
                  </div>
                </div>
              )}

              {stockBreakdown.some((b) => b.aproximado) && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    padding: '10px 14px',
                    background: '#fffbeb',
                    border: '1px solid #fde68a',
                    borderRadius: '8px',
                    fontSize: '12px',
                    fontWeight: 600,
                    color: '#92400e',
                  }}
                >
                  <Info size={14} /> Saldo aproximado: soma de todos os depósitos. O servidor
                  confere o saldo do depósito escolhido ao confirmar.
                </div>
              )}

              {/* Breakdown de ingredientes */}
              <div>
                <div
                  style={{
                    fontSize: '12px',
                    fontWeight: 700,
                    color: 'hsl(var(--text-muted))',
                    marginBottom: '8px',
                  }}
                >
                  Baixa de Estoque por Ingrediente
                </div>
                <div
                  style={{
                    border: '1px solid hsl(var(--border))',
                    borderRadius: '10px',
                    overflow: 'hidden',
                  }}
                >
                  <table className="tabela-quadro">
                    <thead>
                      <tr style={{ background: 'hsl(var(--bg-main))' }}>
                        {['Ingrediente', 'Baixa (kg)', 'Saldo Atual', 'Saldo Após'].map((h, i) => (
                          <th
                            key={i}
                            style={{
                              padding: '10px 12px',
                              textAlign: i === 0 ? 'left' : 'center',
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                            }}
                          >
                            {h}
                          </th>
                        ))}
                      </tr>
                    </thead>
                    <tbody>
                      {stockBreakdown.length === 0 ? (
                        <tr>
                          <td
                            colSpan={4}
                            style={{
                              padding: '20px',
                              textAlign: 'center',
                              fontSize: '12px',
                              color: 'hsl(var(--text-muted))',
                            }}
                          >
                            A dieta selecionada não possui ingredientes cadastrados.
                          </td>
                        </tr>
                      ) : (
                        stockBreakdown.map((b, i) => (
                          <tr
                            key={i}
                            style={{
                              borderTop: '1px solid hsl(var(--border))',
                              background: b.insufficiente ? '#fef2f2' : 'transparent',
                            }}
                          >
                            <td style={{ padding: '10px 12px', fontSize: '13px', fontWeight: 700 }}>
                              {b.nome}
                              {b.produtoId && depositos.length > 1 && (
                                <select
                                  aria-label={`Depósito de ${b.nome}`}
                                  value={
                                    depositoPorInsumo[b.produtoId] ||
                                    ultimoDeposito[b.produtoId] ||
                                    depositoId
                                  }
                                  onChange={(e) =>
                                    setDepositoPorInsumo((prev) => ({
                                      ...prev,
                                      [b.produtoId]: e.target.value,
                                    }))
                                  }
                                  style={{
                                    display: 'block',
                                    marginTop: '4px',
                                    fontSize: '11px',
                                    fontWeight: 500,
                                    maxWidth: '200px',
                                  }}
                                >
                                  {depositos.map((d: any) => (
                                    <option key={d.id} value={d.id}>
                                      Sai de: {d.nome}
                                    </option>
                                  ))}
                                </select>
                              )}
                            </td>
                            <td
                              style={{
                                padding: '10px 12px',
                                textAlign: 'center',
                                fontSize: '13px',
                                fontWeight: 700,
                                color: '#ef4444',
                              }}
                            >
                              −{fmtKg(b.qtdBaixar)}
                            </td>
                            <td
                              style={{
                                padding: '10px 12px',
                                textAlign: 'center',
                                fontSize: '13px',
                                color: 'hsl(var(--text-muted))',
                              }}
                            >
                              {loadingSaldos ? '…' : b.semConversao ? '—' : fmtKg(b.saldoAtual)}
                            </td>
                            <td
                              style={{
                                padding: '10px 12px',
                                textAlign: 'center',
                                fontSize: '13px',
                                fontWeight: 900,
                                color:
                                  b.insufficiente || b.semConversao || b.semVinculo
                                    ? '#b91c1c'
                                    : 'hsl(161 64% 35%)',
                              }}
                            >
                              {b.semVinculo ? (
                                <span style={{ fontSize: '11px' }}>sem produto vinculado</span>
                              ) : b.semConversao ? (
                                <span style={{ fontSize: '11px' }}>
                                  unidade “{b.unidade}” sem conversão p/ kg
                                </span>
                              ) : b.insufficiente ? (
                                <span
                                  style={{
                                    display: 'inline-flex',
                                    alignItems: 'center',
                                    gap: '4px',
                                  }}
                                >
                                  <AlertTriangle size={13} /> {fmtKg(b.saldoApos)} (negativo)
                                </span>
                              ) : (
                                fmtKg(b.saldoApos)
                              )}
                            </td>
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              </div>

              {/* Dieta e depósito */}
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: '1fr 1fr',
                  gap: '12px',
                  fontSize: '12px',
                }}
              >
                <div
                  style={{
                    padding: '12px',
                    background: 'hsl(var(--bg-main))',
                    borderRadius: '8px',
                    border: '1px solid hsl(var(--border))',
                  }}
                >
                  <div
                    style={{
                      fontWeight: 700,
                      color: 'hsl(var(--text-muted))',
                      marginBottom: '4px',
                      fontSize: '10px',
                    }}
                  >
                    Dieta
                  </div>
                  <div style={{ fontWeight: 800 }}>{selectedDieta?.nome || '—'}</div>
                </div>
                <div
                  style={{
                    padding: '12px',
                    background: 'hsl(var(--bg-main))',
                    borderRadius: '8px',
                    border: '1px solid hsl(var(--border))',
                  }}
                >
                  <div
                    style={{
                      fontWeight: 700,
                      color: 'hsl(var(--text-muted))',
                      marginBottom: '4px',
                      fontSize: '10px',
                    }}
                  >
                    Depósito de Origem
                  </div>
                  <div style={{ fontWeight: 800 }}>
                    {selectedDeposito?.nome || '—'}
                    {selectedDeposito?.de_terceiros
                      ? ` (de terceiros: ${selectedDeposito.proprietario_nome || 'outro dono'})`
                      : ''}
                  </div>
                </div>
              </div>

              {!hasStockIssue && !hasIngredientIssue && !dietaSemIngredientes && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    padding: '10px 14px',
                    background: 'hsl(161 64% 39% / 0.08)',
                    border: '1px solid hsl(161 64% 39% / 0.25)',
                    borderRadius: '8px',
                    fontSize: '13px',
                    fontWeight: 700,
                    color: 'hsl(161 64% 35%)',
                  }}
                >
                  <CheckCircle2 size={14} />
                  Tudo certo! Clique em "Lançar Trato" para confirmar a operação e baixar o estoque.
                </div>
              )}
            </div>
          )}

          {/* ── Rodapé de Navegação ─────────────────────────────────────── */}
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              marginTop: '32px',
              paddingTop: '24px',
              borderTop: '1px solid hsl(var(--border))',
            }}
          >
            <button
              type="button"
              className="glass-btn secondary"
              onClick={handlePrev}
              style={{
                opacity: etapa === 0 ? 0 : 1,
                pointerEvents: etapa === 0 ? 'none' : 'auto',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
              }}
            >
              <ArrowLeft size={16} /> Anterior
            </button>

            {etapa < 2 ? (
              <button
                type="button"
                className="primary-btn"
                onClick={handleNext}
                style={{ display: 'flex', alignItems: 'center', gap: '8px' }}
              >
                PRÓXIMO <ArrowRight size={16} />
              </button>
            ) : (
              <div />
            )}
          </div>
        </div>
      </div>
    </SidePanel>
  );
};
