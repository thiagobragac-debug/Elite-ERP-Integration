import { concordar } from '../../lib/concordar';
import React, { useState, useEffect, useMemo } from 'react';
import toast from 'react-hot-toast';
import './DietForm.css';

import {
  Utensils,
  Tag,
  Layers,
  CheckCircle2,
  Wheat,
  Droplets,
  Shuffle,
  DollarSign,
  Scale,
  Activity,
  Flame,
  Zap,
  Lock,
  Calendar,
  Info,
  Stethoscope,
  ShieldCheck,
  FileText,
  ToggleLeft,
  ToggleRight,
  AlertTriangle,
  ChevronRight,
  ArrowLeft,
  ArrowRight,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import {
  UNIDADES_CONSUMO,
  composicaoDieta,
  unidadeConsumo,
  type UnidadeConsumo,
} from '../../utils/dietaComposicao';
import { ConsumptionCart, type ConsumptionItem } from './ConsumptionCart';
import { custoPorKg } from '../../utils/zootecnia';
import { hojeBrasilia } from '../../utils/date';
import { useNutricaoParametros } from '../../hooks/useNutricaoParametros';
import { avisosDaDieta, limparNutricao } from '../../utils/dietaNutricao';
import {
  DietaNutricaoCampos,
  NUTRICAO_VAZIA,
  paraForm,
  type NutricaoForm,
} from './DietaNutricaoCampos';

// ─── Types ────────────────────────────────────────────────────────────────────

interface DietFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  loading?: boolean;
  actionId?: number;
}

type Etapa = 0 | 1 | 2;

// ─── Etapas ──────────────────────────────────────────────────────────────────

const ETAPAS = [
  { id: 0, icon: Tag, nome: '1. Identificação', descricao: 'Nome, tipo e vigência da dieta' },
  {
    id: 1,
    icon: Layers,
    nome: '2. Composição & Custos',
    descricao: 'Ingredientes e cálculo automático',
  },
  {
    id: 2,
    icon: CheckCircle2,
    nome: '3. Parâmetros & Revisão',
    descricao: 'Bromatologia e dados nutricionais',
  },
];

const TIPOS_FORMULACAO = [
  { value: 'Concentrado', label: 'Concentrado', Icon: Layers },
  { value: 'Sal Mineral', label: 'Sal Mineral', Icon: Droplets },
  { value: 'Total Mix', label: 'Total Mix', Icon: Shuffle },
  { value: 'Volumoso', label: 'Volumoso', Icon: Wheat },
  // Suplementação a pasto e semiconfinamento (consumo em g/kg de peso vivo)
  { value: 'Proteinado', label: 'Proteinado', Icon: Flame },
  { value: 'Proteico-energético', label: 'Proteico-energético', Icon: Zap },
  { value: 'Ração de semiconfinamento', label: 'Semiconfinamento', Icon: Layers },
];

/** Unidade do consumo esperado que cada tipo sugere ao ser escolhido. */
const UNIDADE_PADRAO_POR_TIPO: Record<string, UnidadeConsumo> = {
  'Sal Mineral': 'G_CAB_DIA',
  Proteinado: 'G_KG_PV',
  'Proteico-energético': 'G_KG_PV',
  'Ração de semiconfinamento': 'G_KG_PV',
};

const MS_DEFAULTS: Record<string, number> = {
  Concentrado: 88,
  'Sal Mineral': 99,
  'Total Mix': 45,
  Volumoso: 30,
  Proteinado: 88,
  'Proteico-energético': 88,
  'Ração de semiconfinamento': 88,
};

/** Data de hoje no fuso local (toISOString é UTC e vira "amanhã" depois das 21h no Brasil). */
const hojeLocal = () => hojeBrasilia();

const INITIAL_FORM = {
  nome: '',
  tipo: 'Concentrado',
  descricao: '',
  custo_por_kg: '0',
  percentual_ms: '88',
  pb: '',
  ndt: '',
  consumo_esperado: '',
  consumo_unidade: 'PCT_PV' as UnidadeConsumo,
  // 'active' = Liberada para uso imediato | 'inactive' = Bloqueada/inativa
  status: 'active' as 'active' | 'inactive',
  data_vigencia: hojeLocal(),
  vigencia_bloqueante: false,
};

// ─── Componente Principal ─────────────────────────────────────────────────────

export const DietForm: React.FC<DietFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  loading = false,
  actionId,
}) => {
  const isEdit = !!initialData;

  const [form, setForm] = useState({ ...INITIAL_FORM, data_vigencia: hojeLocal() });
  const [ingredients, setIngredients] = useState<ConsumptionItem[]>([]);
  const [etapaAtual, setEtapaAtual] = useState<Etapa>(0);
  const [stepError, setStepError] = useState<string | null>(null);

  // ─── Alvo nutricional e adaptação (BOV-B-17) ──────────────────────────────
  const [nutricao, setNutricao] = useState<NutricaoForm>(NUTRICAO_VAZIA);
  // false = a edição não conseguiu ler a coluna (sem sinal ou banco sem ela): não grava por cima.
  const [nutricaoLida, setNutricaoLida] = useState(true);
  const { limites, exigencias } = useNutricaoParametros();

  useEffect(() => {
    if (!isOpen) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- reset ao abrir/trocar registro
    setNutricao(paraForm(initialData?.nutricao));
    setNutricaoLida(!initialData);
    if (!initialData?.id) {
      return;
    }
    let cancelado = false;
    (async () => {
      try {
        const { data, error } = await (supabase as any)
          .from('dietas')
          .select('nutricao')
          .eq('id', initialData.id)
          .maybeSingle();
        if (!cancelado && !error && data) {
          setNutricao(paraForm(data.nutricao));
          setNutricaoLida(true);
        }
      } catch {
        // segue sem os dados extras
      }
    })();
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, actionId]);

  // ─── Reset ao abrir / mudar registro ──────────────────────────────────────
  useEffect(() => {
    if (!isOpen) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- reset do formulário ao abrir/trocar registro
    setEtapaAtual(0);
    setStepError(null);

    if (initialData) {
      setForm({
        nome: initialData.nome || '',
        tipo: initialData.tipo || 'Concentrado',
        descricao: initialData.descricao || '',
        custo_por_kg: initialData.custo_por_kg?.toString() || '0',
        percentual_ms: initialData.percentual_ms?.toString() || '88',
        pb: initialData.pb?.toString() || '',
        ndt: initialData.ndt?.toString() || '',
        consumo_esperado: initialData.consumo_esperado?.toString() || '',
        consumo_unidade: unidadeConsumo(initialData),
        status: initialData.status || 'active',
        data_vigencia: initialData.data_vigencia || hojeLocal(),
        vigencia_bloqueante: initialData.vigencia_bloqueante ?? false,
      });
      const raw = initialData.ingredientes || [];
      setIngredients(
        raw.map((ing: any) =>
          typeof ing === 'string'
            ? {
                id: Math.random().toString(36).slice(7),
                produto_id: '',
                nome: ing,
                quantidade: 0,
                unidade: 'UN',
                custo_medio: 0,
                deposito_id: '',
              }
            : ing
        )
      );
    } else {
      setForm({ ...INITIAL_FORM, data_vigencia: hojeLocal() });
      setIngredients([]);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, actionId]);

  // ─── Custo automático corrigido ────────────────────────────────────────────
  // Para formulações por % de MN: o custo/kg = soma(custo_i * peso_i) / soma(peso_i)
  // Para Sal Mineral (g/cab): custo total dividido por 1kg equivalente de mistura
  useEffect(() => {
    if (ingredients.length > 0) {
      const totalQty = ingredients.reduce((s, i) => s + (Number(i.quantidade) || 0), 0);
      if (totalQty > 0) {
        // Custo ponderado real: cada ingrediente contribui proporcionalmente ao seu peso na fórmula.
        // O custo do produto é por unidade de ESTOQUE (R$/t, R$/kg...): converte para R$/kg antes
        // de ponderar, senão milho comprado em tonelada entra 1000x mais caro na dieta. Unidade
        // sem conversão para kg (saco, litro) fica com o custo informado, como antes.
        const custoPonderado =
          ingredients.reduce(
            (s, i) =>
              s +
              (custoPorKg(i.custo_medio, i.unidade, i.peso_unitario_kg) ?? (i.custo_medio || 0)) *
                (Number(i.quantidade) || 0),
            0
          ) / totalQty;
        // eslint-disable-next-line react-hooks/set-state-in-effect -- custo derivado dos ingredientes (campo editável)
        setForm((p) => ({ ...p, custo_por_kg: custoPonderado.toFixed(4) }));
      }
    }
  }, [ingredients]);

  // ─── MS default ao trocar tipo ───────────────────────────────────────────
  useEffect(() => {
    if (!isEdit) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- MS padrão ao trocar o tipo
      setForm((p) => ({
        ...p,
        percentual_ms: String(MS_DEFAULTS[p.tipo] ?? 88),
        consumo_unidade: UNIDADE_PADRAO_POR_TIPO[p.tipo] ?? 'PCT_PV',
      }));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [form.tipo]);

  // ─── Composição pelos ingredientes (NUT-04) ───────────────────────────────
  // MS, PB e NDT de cada insumo vêm do cadastro (sempre o valor atual, não a foto da dieta).
  const [teoresInsumos, setTeoresInsumos] = useState<
    Record<
      string,
      {
        ms_pct: number | null;
        pb_pct_ms: number | null;
        ndt_pct_ms: number | null;
        fdn_pct_ms?: number | null;
        volumoso?: boolean;
        principio_ativo?: string | null;
        carencia_dias?: number;
      }
    >
  >({});
  const idsIngredientes = useMemo(
    () =>
      Array.from(new Set(ingredients.map((i) => i.produto_id).filter(Boolean)))
        .sort()
        .join(','),
    [ingredients]
  );
  useEffect(() => {
    if (!isOpen || !idsIngredientes) {
      return;
    }
    let cancelado = false;
    (async () => {
      try {
        const { data } = await (supabase as any)
          .from('produtos')
          .select(
            'id, ms_pct, pb_pct_ms, ndt_pct_ms, fdn_pct_ms, volumoso, principio_ativo, carencia_abate_dias, carencia_leite_dias'
          )
          .in('id', idsIngredientes.split(','));
        if (cancelado || !Array.isArray(data)) {
          return;
        }
        const mapa: typeof teoresInsumos = {};
        data.forEach((r: any) => {
          mapa[String(r.id)] = {
            ms_pct: r.ms_pct == null ? null : Number(r.ms_pct),
            pb_pct_ms: r.pb_pct_ms == null ? null : Number(r.pb_pct_ms),
            ndt_pct_ms: r.ndt_pct_ms == null ? null : Number(r.ndt_pct_ms),
            fdn_pct_ms: r.fdn_pct_ms == null ? null : Number(r.fdn_pct_ms),
            volumoso: r.volumoso === true,
            principio_ativo: r.principio_ativo ?? null,
            carencia_dias: Math.max(
              Number(r.carencia_abate_dias) || 0,
              Number(r.carencia_leite_dias) || 0
            ),
          };
        });
        setTeoresInsumos(mapa);
      } catch {
        // sem os teores o formulário segue com a digitação, como antes
      }
    })();
    return () => {
      cancelado = true;
    };
  }, [isOpen, idsIngredientes]);

  const composicao = useMemo(
    () =>
      composicaoDieta(
        ingredients.map((i) => ({
          quantidade: Number(i.quantidade) || 0,
          ...teoresInsumos[i.produto_id],
        }))
      ),
    [ingredients, teoresInsumos]
  );
  // Sal mineral guarda g/cab/dia: a MS dele é fixa (99%), não sai da soma.
  const msAuto = composicao.msCompleta && form.tipo !== 'Sal Mineral';
  const pbAuto = msAuto && composicao.pb != null;
  const ndtAuto = msAuto && composicao.ndt != null;
  useEffect(() => {
    if (!msAuto) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- MS/PB/NDT derivados dos ingredientes
    setForm((p) => ({
      ...p,
      percentual_ms: (composicao.ms as number).toFixed(1),
      pb: composicao.pb != null ? composicao.pb.toFixed(1) : p.pb,
      ndt: composicao.ndt != null ? composicao.ndt.toFixed(1) : p.ndt,
    }));
  }, [msAuto, composicao]);

  // B-14: FDN e volumoso saem dos insumos quando cadastrados
  useEffect(() => {
    if (!msAuto || (composicao.fdn == null && composicao.volumosoPct == null)) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- derivado dos ingredientes
    setNutricao((p) => ({
      ...p,
      ...(composicao.fdn != null ? { fdn_pct_ms: composicao.fdn.toFixed(1) } : {}),
      ...(composicao.volumosoPct != null
        ? { volumoso_pct_ms: composicao.volumosoPct.toFixed(1) }
        : {}),
    }));
  }, [msAuto, composicao]);

  const avisosNutricao = useMemo(
    () =>
      avisosDaDieta({
        pb: form.pb,
        ndt: form.ndt,
        nutricao: limparNutricao(nutricao),
        ingredientes: ingredients.map((i, idx) => ({
          nome: i.nome,
          principio_ativo: teoresInsumos[i.produto_id]?.principio_ativo,
          carencia_dias: teoresInsumos[i.produto_id]?.carencia_dias,
          inclusaoMsPct: composicao.inclusaoMsPct[idx],
        })),
        limites,
        exigencias,
      }),
    [form.pb, form.ndt, nutricao, ingredients, teoresInsumos, composicao, limites, exigencias]
  );

  // ─── Engine nutricional ──────────────────────────────────────────────────
  const dietStats = useMemo(() => {
    const custo = parseFloat(form.custo_por_kg) || 0;
    const ms = parseFloat(form.percentual_ms) || 0;
    const pb = parseFloat(form.pb) || 0;
    const ndt = parseFloat(form.ndt) || 0;
    const custoMS = ms > 0 ? custo / (ms / 100) : 0;
    const badges: { icon: React.ElementType; text: string; color: string }[] = [];
    if (pb > 25) {
      badges.push({ icon: Flame, text: 'Alto Teor Proteico', color: '#eab308' });
    }
    if (ndt > 75) {
      badges.push({ icon: Zap, text: 'Super Energética', color: '#8b5cf6' });
    }
    if (ms < 35) {
      badges.push({ icon: Droplets, text: 'Alta Umidade', color: '#3b82f6' });
    }
    if (ms > 90) {
      badges.push({ icon: ShieldCheck, text: 'Baixo Teor Hídrico', color: '#10b981' });
    }
    return { custo, custoMS, badges };
  }, [form.custo_por_kg, form.percentual_ms, form.pb, form.ndt]);

  // ─── Validação ───────────────────────────────────────────────────────────
  const validate = (step: Etapa): string | null => {
    if (step === 0 && !form.nome.trim()) {
      return 'O nome da dieta é obrigatório.';
    }
    return null;
  };

  const handleNext = () => {
    const preenchidos = semLinhasVazias(ingredients);
    if (etapaAtual === 1 && preenchidos.length !== ingredients.length) {
      setIngredients(preenchidos);
    }
    const err =
      validate(etapaAtual) ?? (etapaAtual === 1 ? validateIngredientes(preenchidos) : null);
    if (err) {
      setStepError(err);
      return;
    }
    setStepError(null);
    setEtapaAtual((s) => Math.min(s + 1, 2) as Etapa);
  };

  const handlePrev = () => {
    setStepError(null);
    setEtapaAtual((s) => Math.max(s - 1, 0) as Etapa);
  };

  // Linha adicionada e deixada em branco não é ingrediente: sai sozinha ao avançar ou salvar.
  const semLinhasVazias = (lista: ConsumptionItem[]) =>
    lista.filter((i) => i.produto_id || i.nome?.trim() || Number(i.quantidade) > 0);

  // Ingredientes: ao menos um, todos vinculados a um produto do estoque (sem isso o
  // trato não consegue baixar insumo) e com quantidade > 0.
  const validateIngredientes = (lista: ConsumptionItem[]): string | null => {
    if (lista.length === 0) {
      return 'Adicione pelo menos um ingrediente à dieta.';
    }
    if (lista.some((i) => !i.produto_id)) {
      return 'Há ingrediente sem produto vinculado ao estoque. Remova-o e selecione o insumo na lista.';
    }
    const semQtd = lista.find((i) => !(Number(i.quantidade) > 0));
    if (semQtd) {
      return `Informe a quantidade de "${semQtd.nome || 'ingrediente'}".`;
    }
    return null;
  };

  // Salvar vale de qualquer etapa: valida tudo e leva o usuário até a etapa do problema
  // (antes o botão rodapé salvava sem nome/ingredientes e a mensagem de consumo
  // aparecia numa etapa que não tinha o campo).
  const handleSave = () => {
    const preenchidos = semLinhasVazias(ingredients);
    if (preenchidos.length !== ingredients.length) {
      setIngredients(preenchidos);
    }
    const ms = parseFloat(form.percentual_ms);
    const consumo = parseFloat(form.consumo_esperado);
    const problemas: [Etapa, string | null][] = [
      [0, validate(0)],
      [1, validateIngredientes(preenchidos)],
      [
        1,
        form.tipo !== 'Sal Mineral' && !(ms >= 1 && ms <= 100)
          ? 'A matéria seca (% MS) deve estar entre 1 e 100.'
          : null,
      ],
      [
        2,
        !form.consumo_esperado || !(consumo > 0)
          ? 'Preencha o consumo esperado para concluir.'
          : null,
      ],
      [
        2,
        form.pb && (parseFloat(form.pb) < 0 || parseFloat(form.pb) > 100)
          ? 'Proteína bruta (PB) deve estar entre 0 e 100%.'
          : null,
      ],
      [
        2,
        form.ndt && (parseFloat(form.ndt) < 0 || parseFloat(form.ndt) > 100)
          ? 'NDT deve estar entre 0 e 100%.'
          : null,
      ],
    ];
    const primeiro = problemas.find(([, msg]) => !!msg);
    if (primeiro) {
      setEtapaAtual(primeiro[0]);
      setStepError(primeiro[1]);
      // O aviso dentro da etapa pode ficar fora da vista (painel rolado): diz também no topo.
      toast.error(primeiro[1] as string);
      return;
    }
    setStepError(null);
    // Formulação que não fecha 100% fica bloqueada: salva o rascunho, mas não entra no trato.
    const somaPct = preenchidos.reduce((t, i) => t + (Number(i.quantidade) || 0), 0);
    const incompleta = form.tipo !== 'Sal Mineral' && Math.abs(somaPct - 100) > 0.5;
    if (incompleta && form.status === 'active') {
      toast(
        `A formulação soma ${somaPct.toFixed(1)}%: a dieta foi salva como Bloqueada até fechar 100%.`,
        { icon: '⚠️', duration: 8000 }
      );
    }
    onSubmit({
      nome: form.nome,
      tipo: form.tipo,
      ingredientes: preenchidos,
      custo_por_kg: form.custo_por_kg,
      percentual_ms: form.percentual_ms,
      descricao: form.descricao,
      status: incompleta ? 'inactive' : form.status,
      data_vigencia: form.data_vigencia || null,
      vigencia_bloqueante: form.vigencia_bloqueante,
      pb: form.pb,
      ndt: form.ndt,
      consumo_esperado: form.consumo_esperado,
      consumo_unidade: form.consumo_unidade,
      // undefined = não mexer na coluna
      nutricao: nutricaoLida ? limparNutricao(nutricao) : undefined,
    });
  };

  const etapaCompleta = (e: Etapa): boolean => {
    if (e === 0) {
      return !!form.nome.trim();
    }
    if (e === 1) {
      return semLinhasVazias(ingredients).length > 0;
    }
    return false;
  };

  // ─── Render ──────────────────────────────────────────────────────────────
  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title={isEdit ? 'Editar Dieta' : 'Nova Dieta / Formulação'}
      subtitle="Defina os ingredientes e parâmetros nutricionais."
      icon={Utensils}
      size="xlarge"
      onCancel={() => {
        onClose();
      }}
      onSubmit={handleSave}
      loading={loading}
      submitLabel={isEdit ? 'Atualizar Dieta' : 'Salvar Dieta'}
    >
      <div style={{ display: 'flex', gap: '24px' }}>
        {/* Left Sidebar - Phase Navigation */}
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
            const isCompleted = etapaCompleta(idx as Etapa);
            const isActive = etapaAtual === idx;
            const Icon = et.icon;

            return (
              <button
                key={et.id}
                type="button"
                onClick={() => {
                  // Allow clicking if it's a previous step, or if all previous steps are complete
                  let canClick = true;
                  for (let i = 0; i < idx; i++) {
                    if (!etapaCompleta(i as Etapa)) {
                      canClick = false;
                    }
                  }
                  if (canClick) {
                    setStepError(null);
                    setEtapaAtual(idx as Etapa);
                  }
                }}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                  padding: '12px',
                  borderRadius: '12px',
                  border: 'none',
                  background: isActive ? `hsl(217 91% 50% / 0.15)` : 'transparent',
                  color: isActive ? 'hsl(217 91% 50%)' : 'hsl(var(--text-secondary))',
                  cursor: 'pointer',
                  textAlign: 'left',
                  fontWeight: isActive ? 700 : 500,
                  transition: 'all 0.2s',
                  boxShadow: isActive ? `inset 3px 0 0 hsl(217 91% 50%)` : 'none',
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
                        ? `hsl(217 91% 50% / 0.3)`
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
                        color: 'inherit',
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

        {/* Right Content - Form Fields */}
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
              {ETAPAS[etapaAtual].nome}
            </h3>
            <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
              {ETAPAS[etapaAtual].descricao}
            </p>
          </div>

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

          {etapaAtual === 0 && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <FileText size={14} /> Nome da Dieta
                  </label>
                  <input
                    className="tauze-input"
                    type="text"
                    placeholder="Ex: Ração Engorda 18%, Suplemento Seca..."
                    value={form.nome}
                    onChange={(e) => setForm((p) => ({ ...p, nome: e.target.value.toUpperCase() }))}
                    autoFocus
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Activity size={14} /> Status
                  </label>
                  <div
                    style={{ display: 'grid', gridTemplateColumns: 'repeat(2, 1fr)', gap: '8px' }}
                  >
                    <button
                      type="button"
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        gap: '6px',
                        padding: '9px 12px',
                        borderRadius: '8px',
                        border: '1px solid',
                        borderColor: form.status === 'active' ? '#10b981' : 'hsl(var(--border))',
                        background: form.status === 'active' ? '#10b98114' : 'hsl(var(--bg-main))',
                        color: form.status === 'active' ? '#10b981' : 'hsl(var(--text-muted))',
                        cursor: 'pointer',
                        fontSize: '12px',
                        fontWeight: 700,
                        transition: 'all 0.18s',
                      }}
                      onClick={() => setForm((p) => ({ ...p, status: 'active' }))}
                    >
                      <CheckCircle2 size={16} /> Liberada
                    </button>
                    <button
                      type="button"
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        gap: '6px',
                        padding: '9px 12px',
                        borderRadius: '8px',
                        border: '1px solid',
                        borderColor: form.status === 'inactive' ? '#ef4444' : 'hsl(var(--border))',
                        background:
                          form.status === 'inactive' ? '#ef444414' : 'hsl(var(--bg-main))',
                        color: form.status === 'inactive' ? '#ef4444' : 'hsl(var(--text-muted))',
                        cursor: 'pointer',
                        fontSize: '12px',
                        fontWeight: 700,
                        transition: 'all 0.18s',
                      }}
                      onClick={() => setForm((p) => ({ ...p, status: 'inactive' }))}
                    >
                      <Lock size={16} /> Bloqueada
                    </button>
                  </div>
                </div>
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Stethoscope size={14} /> Tipo de Formulação
                </label>
                <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: '8px' }}>
                  {TIPOS_FORMULACAO.map(({ value, label, Icon }) => (
                    <button
                      key={value}
                      type="button"
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        alignItems: 'center',
                        gap: '5px',
                        padding: '12px 8px',
                        borderRadius: '10px',
                        border: '2px solid',
                        borderColor:
                          form.tipo === value ? 'hsl(217 91% 50%)' : 'hsl(var(--border))',
                        background:
                          form.tipo === value ? 'hsl(217 91% 50% / 0.08)' : 'hsl(var(--bg-main))',
                        color: form.tipo === value ? 'hsl(217 91% 50%)' : 'hsl(var(--text-muted))',
                        cursor: 'pointer',
                        fontSize: '11px',
                        fontWeight: form.tipo === value ? 800 : 600,
                        transition: 'all 0.18s',
                      }}
                      onClick={() => setForm((p) => ({ ...p, tipo: value }))}
                    >
                      <Icon size={20} />
                      {label}
                    </button>
                  ))}
                </div>
              </div>

              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Calendar size={14} /> Data de Vigência
                  </label>
                  <input
                    className="tauze-input"
                    type="date"
                    value={form.data_vigencia}
                    onChange={(e) => setForm((p) => ({ ...p, data_vigencia: e.target.value }))}
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Info size={14} /> Comportamento da Vigência
                  </label>
                  <button
                    type="button"
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '10px',
                      background: 'none',
                      border: '1px solid',
                      borderColor: form.vigencia_bloqueante ? '#ef4444' : 'hsl(var(--border))',
                      borderRadius: '8px',
                      padding: '8px 12px',
                      cursor: 'pointer',
                      textAlign: 'left',
                      color: 'hsl(var(--text-main))',
                    }}
                    onClick={() =>
                      setForm((p) => ({ ...p, vigencia_bloqueante: !p.vigencia_bloqueante }))
                    }
                  >
                    {form.vigencia_bloqueante ? (
                      <ToggleRight size={18} color="#ef4444" />
                    ) : (
                      <ToggleLeft size={18} color="hsl(var(--text-muted))" />
                    )}
                    <div>
                      <div
                        style={{
                          fontSize: '12px',
                          fontWeight: 700,
                          color: form.vigencia_bloqueante ? '#ef4444' : 'hsl(var(--text-main))',
                        }}
                      >
                        {form.vigencia_bloqueante
                          ? 'Bloquear uso antes da data'
                          : 'Apenas informativo'}
                      </div>
                      <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                        {form.vigencia_bloqueante
                          ? 'Indisponível para tratos antes desta data'
                          : 'Data registrada, sem restrição de uso'}
                      </div>
                    </div>
                  </button>
                </div>
              </div>
            </div>
          )}

          {etapaAtual === 1 && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label" style={{ justifyContent: 'space-between' }}>
                    <span style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                      <DollarSign size={14} /> Custo MN (R$/kg)
                    </span>
                    {ingredients.length > 0 && (
                      <span
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '3px',
                          fontSize: '10px',
                          color: '#10b981',
                          fontWeight: 700,
                        }}
                      >
                        <Lock size={10} /> Automático
                      </span>
                    )}
                  </label>
                  <input
                    className="tauze-input"
                    type="number"
                    step="0.01"
                    placeholder="0.00"
                    value={form.custo_por_kg}
                    onChange={(e) => setForm((p) => ({ ...p, custo_por_kg: e.target.value }))}
                    readOnly={ingredients.length > 0}
                    style={
                      ingredients.length > 0 ? { color: '#10b981', fontWeight: 800 } : undefined
                    }
                  />
                  {dietStats.custoMS > 0 && (
                    <div
                      className="tauze-field-hint"
                      style={{
                        color: 'hsl(161 64% 39%)',
                        fontSize: '11px',
                        fontWeight: 700,
                        marginTop: '6px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '4px',
                      }}
                    >
                      <DollarSign size={12} /> Custo MS: R$ {dietStats.custoMS.toFixed(2)} / kg
                    </div>
                  )}
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Activity size={14} /> Matéria Seca (% MS)
                  </label>
                  {form.tipo === 'Sal Mineral' ? (
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                        padding: '9px 12px',
                        borderRadius: '8px',
                        background: 'hsl(var(--bg-main))',
                        border: '1px solid hsl(var(--border))',
                        color: 'hsl(var(--text-muted))',
                        fontSize: '13px',
                        fontWeight: 700,
                      }}
                    >
                      <Lock size={13} /> 99% MS — padrão Sal Mineral
                    </div>
                  ) : (
                    <input
                      className="tauze-input"
                      type="number"
                      step="1"
                      min="1"
                      max="100"
                      value={form.percentual_ms}
                      readOnly={msAuto}
                      title={
                        msAuto ? 'Calculada pelos ingredientes (cadastro do insumo)' : undefined
                      }
                      onChange={(e) => setForm((p) => ({ ...p, percentual_ms: e.target.value }))}
                    />
                  )}
                  {msAuto && (
                    <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                      Calculada pelos ingredientes. Para digitar, deixe algum insumo sem MS.
                    </span>
                  )}
                  {!msAuto && form.tipo !== 'Sal Mineral' && ingredients.length > 0 && (
                    <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                      {concordar(
                        `${composicao.semMs} insumo(s) sem MS no cadastro: digite a MS ou cadastre o teor no insumo para calcular sozinha.`
                      )}
                    </span>
                  )}
                </div>
              </div>

              {msAuto && ingredients.length > 1 && (
                <p style={{ fontSize: '12px', margin: '0 0 8px' }}>
                  Na matéria seca:{' '}
                  {ingredients
                    .map((i, idx) =>
                      composicao.inclusaoMsPct[idx] == null
                        ? null
                        : `${i.nome} ${composicao.inclusaoMsPct[idx]!.toFixed(1)}%`
                    )
                    .filter(Boolean)
                    .join(' · ')}
                </p>
              )}

              <ConsumptionCart
                items={ingredients}
                onChange={setIngredients}
                mode="formulation"
                title="Composição da Dieta"
                subtitle={`Adicione ingredientes (${form.tipo === 'Sal Mineral' ? 'g/cabeça/dia' : '% na matéria natural'})${composicao.msCompleta ? ' — MS, PB e NDT saem da soma' : ''}`}
                filterModule="bovinocultura_nutricao"
              />
            </div>
          )}

          {etapaAtual === 2 && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              {dietStats.badges.length > 0 && (
                <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
                  {dietStats.badges.map((b, i) => {
                    const BIcon = b.icon;
                    return (
                      <div
                        key={i}
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '6px',
                          padding: '5px 11px',
                          borderRadius: '20px',
                          fontSize: '11px',
                          fontWeight: 700,
                          background: `${b.color}18`,
                          border: `1px solid ${b.color}40`,
                          color: b.color,
                        }}
                      >
                        <BIcon size={13} /> {b.text}
                      </div>
                    );
                  })}
                </div>
              )}

              <div className="tauze-input-grid grid-col-3">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Flame size={14} /> Proteína Bruta (PB %)
                  </label>
                  <input
                    className="tauze-input"
                    type="number"
                    step="0.1"
                    placeholder="Ex: 18"
                    value={form.pb}
                    readOnly={pbAuto}
                    onChange={(e) => setForm((p) => ({ ...p, pb: e.target.value }))}
                  />
                </div>
                {form.tipo !== 'Sal Mineral' && (
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Zap size={14} /> NDT (Energia %)
                    </label>
                    <input
                      className="tauze-input"
                      type="number"
                      step="0.1"
                      placeholder="Ex: 78"
                      value={form.ndt}
                      readOnly={ndtAuto}
                      onChange={(e) => setForm((p) => ({ ...p, ndt: e.target.value }))}
                    />
                  </div>
                )}
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Scale size={14} /> Consumo Esperado
                  </label>
                  <input
                    className="tauze-input"
                    type="number"
                    step="0.1"
                    placeholder={
                      form.consumo_unidade === 'G_CAB_DIA'
                        ? 'Ex: 120'
                        : form.consumo_unidade === 'G_KG_PV'
                          ? 'Ex: 1'
                          : 'Ex: 2.2'
                    }
                    value={form.consumo_esperado}
                    onChange={(e) => setForm((p) => ({ ...p, consumo_esperado: e.target.value }))}
                  />
                  <span
                    style={{
                      fontSize: '11px',
                      color: 'hsl(var(--text-muted))',
                      marginTop: '4px',
                      display: 'block',
                    }}
                  >
                    {UNIDADES_CONSUMO.find((u) => u.value === form.consumo_unidade)?.sufixo}
                  </span>
                  {((form.consumo_unidade === 'PCT_PV' && Number(form.consumo_esperado) > 3.5) ||
                    (form.consumo_unidade === 'G_KG_PV' && Number(form.consumo_esperado) > 35)) && (
                    <span role="alert" style={{ fontSize: '11px', color: '#b45309' }}>
                      Acima de 3,5% do peso vivo o animal dificilmente consome. Confira o valor e a
                      unidade.
                    </span>
                  )}
                  <select
                    className="tauze-input"
                    aria-label="Unidade do consumo esperado"
                    style={{ marginTop: '6px' }}
                    value={form.consumo_unidade}
                    onChange={(e) =>
                      setForm((p) => ({ ...p, consumo_unidade: e.target.value as UnidadeConsumo }))
                    }
                  >
                    {UNIDADES_CONSUMO.map((u) => (
                      <option key={u.value} value={u.value}>
                        {u.label}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <DietaNutricaoCampos
                valor={nutricao}
                onChange={setNutricao}
                dietaId={initialData?.id}
                avisos={avisosNutricao}
              />

              <div className="tauze-field-group" style={{ gridColumn: 'span 3' }}>
                <label className="tauze-label">
                  <FileText size={14} /> Descrição / Observações
                </label>
                <textarea
                  className="tauze-input tauze-textarea"
                  rows={3}
                  placeholder="Notas sobre a formulação, período de uso, restrições..."
                  value={form.descricao}
                  onChange={(e) => setForm((p) => ({ ...p, descricao: e.target.value }))}
                  style={{ resize: 'vertical', minHeight: '80px', lineHeight: '1.5' }}
                />
              </div>
            </div>
          )}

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
              disabled={etapaAtual === 0}
              style={{
                opacity: etapaAtual === 0 ? 0 : 1,
                pointerEvents: etapaAtual === 0 ? 'none' : 'auto',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
              }}
            >
              <ArrowLeft size={16} /> Anterior
            </button>

            {etapaAtual < 2 ? (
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
