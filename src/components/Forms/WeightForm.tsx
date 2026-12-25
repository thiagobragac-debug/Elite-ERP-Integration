import { arrobasVivas, soDaEspecie } from '../../constants/especies';
import { useCriacao } from '../../hooks/useCriacao';
import { SEM_RACA } from '../../constants/livestock';
import { decimal, quantia } from '../../utils/format';
import { semSinalAgora } from '../../lib/conexao';
import { quantos } from '../../lib/concordar';
import { showValidationAlert } from '../../utils/validationAlert';
/* eslint-disable react-hooks/set-state-in-effect */
/* eslint-disable react-hooks/exhaustive-deps */
/* eslint-disable @typescript-eslint/no-explicit-any */
import React, { useState, useEffect, useRef, useMemo, useCallback } from 'react';
import { createPortal } from 'react-dom';
import { motion, AnimatePresence } from 'framer-motion';
import { useFormDraft } from '../../hooks/useFormDraft';
import './WeightForm.css';

import {
  Scale,
  Calendar,
  Search,
  FileText,
  Hash,
  Activity,
  AlertTriangle,
  Award,
  X,
  CheckCircle2,
  TrendingUp,
  SkipForward,
  Clock,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { CampoNumero } from '../Form/CampoNumero';
import { referenciaDaPesagem } from '../../utils/referenciaPesagem';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import toast from 'react-hot-toast';
import { DateInput } from '../../components/Form/DateInput';
import { fetchAllRows } from '../../utils/supabasePaging';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { TIPOS_PESAGEM, gmdDoPar, textoGmdAjustado } from '../../utils/curral';
import {
  FILTRO_ANIMAL_PESAVEL,
  classifyVariation,
  computeGmd,
  daysBetween,
  metaAbateKg,
  limitesDePesagem,
  gmdLevel,
  isGmdImplausivel,
  parseLocalDate,
  projectDaysToTarget,
} from '../../utils/zootecnia';

interface WeightFormProps {
  isOpen: boolean;
  onClose: () => void;
  /** Deve REJEITAR (throw) quando o salvamento falhar, para o painel não fechar nem apagar o rascunho. */
  onSubmit: (data: any) => void | Promise<unknown>;
  /** Troca este formulário pela pesagem em massa. */
  onPesarLote?: () => void;
  initialData?: any;
  loading?: boolean;
  actionId?: number;
}

// ECC Labels
const eccLabels: Record<number, { label: string; color: string; bg: string }> = {
  1: { label: 'Emaciado', color: 'hsl(0 84% 60%)', bg: 'hsl(0 84% 60% / 0.1)' },
  2: { label: 'Magro', color: 'hsl(25 95% 55%)', bg: 'hsl(25 95% 55% / 0.1)' },
  3: { label: 'Moderado', color: 'hsl(38 92% 50%)', bg: 'hsl(38 92% 50% / 0.1)' },
  4: { label: 'Bom Estado', color: 'hsl(142 71% 45%)', bg: 'hsl(142 71% 45% / 0.1)' },
  5: { label: 'Gordo', color: 'hsl(210 100% 50%)', bg: 'hsl(210 100% 50% / 0.1)' },
};

// #4 — simple sparkline SVG
const SparklineChart = ({ weightHistory }: { weightHistory: any[] }) => {
  if (weightHistory.length < 2) {
    return null;
  }
  const values = weightHistory.map((w) => Number(w.peso));
  const min = Math.min(...values);
  const max = Math.max(...values);
  const range = max - min || 1;
  const W = 120,
    H = 32,
    pad = 4;
  const points = values
    .map((v, i) => {
      const x = pad + (i / (values.length - 1)) * (W - pad * 2);
      const y = H - pad - ((v - min) / range) * (H - pad * 2);
      return `${x},${y}`;
    })
    .join(' ');

  const lastVal = values[values.length - 1];
  const prevVal = values[values.length - 2];
  const trend = lastVal >= prevVal ? 'hsl(142 71% 45%)' : 'hsl(0 84% 60%)';

  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: '8px', marginTop: '6px' }}>
      <svg width={W} height={H} style={{ overflow: 'visible' }}>
        <polyline
          fill="none"
          stroke={trend}
          strokeWidth="2"
          strokeLinecap="round"
          strokeLinejoin="round"
          points={points}
        />
        {values.map((v, i) => {
          const x = pad + (i / (values.length - 1)) * (W - pad * 2);
          const y = H - pad - ((v - min) / range) * (H - pad * 2);
          return (
            <circle
              key={i}
              cx={x}
              cy={y}
              r={i === values.length - 1 ? 4 : 2.5}
              fill={i === values.length - 1 ? trend : 'hsl(var(--bg-card))'}
              stroke={trend}
              strokeWidth="1.5"
            />
          );
        })}
      </svg>
      <span style={{ fontSize: '10px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}>
        Últimas {values.length} pesagens
      </span>
    </div>
  );
};

const getTodayStr = () => {
  const d = new Date();
  const year = d.getFullYear();
  const month = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
};

export const WeightForm: React.FC<WeightFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  onPesarLote,
  initialData,
  actionId,
}) => {
  const { activeFarm, activeTenantId, isGlobalMode } = useTenant();
  const { especieId } = useCriacao();
  const { quebraJejumPct, pesoBoiGordo } = useParametrosPecuaria();
  const [animals, setAnimals] = useState<any[]>([]);
  // Pesagens do animal, da mais recente para a mais antiga; null = ainda não carregou.
  const [historico, setHistorico] = useState<any[] | null>(null);
  const buscaHistoricoRef = useRef(0);
  const [todayCount, setTodayCount] = useState(0);
  const [animalSelected, setAnimalSelected] = useState<any>(null);
  // Smart Session History: animais pesados nesta sessão de trabalho (hoje)
  const [todayWeighedAnimals, setTodayWeighedAnimals] = useState<any[]>([]);
  // Confirmação obrigatória quando variação de peso é extrema (>30%)
  const [weightConfirmed, setWeightConfirmed] = useState(false);
  // Rect do input de busca para posicionar o dropdown via portal
  const [dropdownRect, setDropdownRect] = useState<DOMRect | null>(null);
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `weight_form_${activeTenantId}`,
    initialState: {
      animal_id: '',
      data_pesagem: getTodayStr(),
      peso: '',
      ecc: null as number | null,
      observacao: '',
      // REB-34: tipo da pesagem e condição (jejum)
      tipo: 'ROTINA' as string,
      em_jejum: false,
    },
    isOpen,
    isEditMode: !!initialData,
  });

  // A comparação depende da DATA informada: trocar a data troca a pesagem de referência.
  const lastWeighing = useMemo(
    () =>
      historico && animalSelected
        ? referenciaDaPesagem(
            historico,
            formData.data_pesagem,
            // Na edição, o peso atual do cadastro pode ser o desta mesma pesagem.
            initialData ? { ...animalSelected, peso_atual: null } : animalSelected
          )
        : null,
    [historico, animalSelected, formData.data_pesagem, initialData]
  );
  const weightHistory = useMemo(() => (historico ?? []).slice(0, 5).reverse(), [historico]);

  const [searchQuery, setSearchQuery] = useState('');
  const [showDropdown, setShowDropdown] = useState(false);
  const [loading, setLoading] = useState(false);
  const [animalsLoading, setAnimalsLoading] = useState(false);
  const pesoInputRef = useRef<HTMLInputElement>(null);
  const searchRef = useRef<HTMLDivElement>(null);
  const searchInputRef = useRef<HTMLInputElement>(null);
  const dropdownRef = useRef<HTMLDivElement>(null);

  // Close dropdown on outside click — ignora cliques dentro do portal do dropdown
  useEffect(() => {
    const handleClickOutside = (e: MouseEvent) => {
      const target = e.target as Node;
      const insideSearch = searchRef.current?.contains(target);
      const insideDropdown = dropdownRef.current?.contains(target);
      if (!insideSearch && !insideDropdown) {
        setShowDropdown(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  const resetForm = (keepDate = false) => {
    setFormData({
      animal_id: '',
      data_pesagem: keepDate ? formData.data_pesagem : getTodayStr(),
      peso: '',
      ecc: null,
      observacao: '',
      tipo: keepDate ? (formData.tipo ?? 'ROTINA') : 'ROTINA',
      em_jejum: keepDate ? !!formData.em_jejum : false,
    });
    setSearchQuery('');
    setHistorico(null);
    setAnimalSelected(null);
    setWeightConfirmed(false);
  };

  const fetchAnimals = async () => {
    try {
      if (!activeTenantId) {
        toast.error('Sessão sem tenant ativo. Faça login novamente.');
        return;
      }
      setAnimalsLoading(true);
      // Só animais que ainda podem ser pesados (status do banco é MAIÚSCULO; NULL é aceito).
      // Paginado: o Supabase corta em 1.000 linhas e rebanhos maiores perdiam animais.
      let data: any[] = [];
      try {
        data = await fetchAllRows<any>((from, to) => {
          let q = supabase
            .from('animais')
            .select(
              'id, brinco, peso_inicial, peso_atual, created_at, raca, especie_id, categoria, sexo, data_nascimento, data_entrada'
            )
            .eq('tenant_id', activeTenantId)
            // Animais excluídos (soft-delete) não podem receber pesagem.
            .is('deleted_at', null)
            .or(FILTRO_ANIMAL_PESAVEL)
            .order('brinco', { ascending: true })
            .order('id', { ascending: true });
          if (!isGlobalMode && activeFarm?.id) {
            q = q.or(`fazenda_id.eq.${activeFarm.id},fazenda_id.is.null`);
          }
          return soDaEspecie(q, especieId).range(from, to) as any;
        });
      } catch (e: any) {
        toast.error(`Erro ao carregar animais: ${e.message}`);
        return;
      }
      setAnimals(data);
      if (data && formData.animal_id) {
        const animal = data.find((a) => a.id === formData.animal_id);
        if (animal) {
          setSearchQuery(animal.brinco);
          setAnimalSelected(animal);
        }
      }
    } catch (err: any) {
      toast.error(`Erro inesperado: ${err?.message ?? String(err)}`);
    } finally {
      setAnimalsLoading(false);
    }
  };

  const fetchTodayCount = async () => {
    try {
      if (!activeTenantId) {
        return;
      }
      const today = getTodayStr();

      // Contador total
      const { count } = await soDaEspecie(
        supabase
          .from('pesagens')
          .select('id', { count: 'exact', head: true })
          .eq('tenant_id', activeTenantId)
          .eq('data_pesagem', today),
        especieId
      );
      setTodayCount(count || 0);

      // Smart Session History: últimos 8 animais pesados hoje com dados do animal
      const { data: sessionData } = await soDaEspecie(
        supabase
          .from('pesagens')
          .select('animal_id, peso, animais(brinco, raca, categoria, sexo)')
          .eq('tenant_id', activeTenantId)
          .eq('data_pesagem', today),
        especieId
      )
        .order('created_at', { ascending: false })
        .limit(8);

      if (sessionData) {
        // Deduplica por animal_id, mantendo o mais recente
        const seen = new Set<string>();
        const unique = sessionData.filter((p: any) => {
          if (seen.has(p.animal_id)) {
            return false;
          }
          seen.add(p.animal_id);
          return true;
        });
        setTodayWeighedAnimals(unique);
      }
    } catch {
      /* noop */
    }
  };

  const fetchLastWeight = async (animalId: string, excludeId?: string) => {
    const busca = ++buscaHistoricoRef.current;
    try {
      let query = supabase
        .from('pesagens')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .eq('animal_id', animalId);
      if (excludeId) {
        query = query.neq('id', excludeId);
      }
      const { data } = await query.order('data_pesagem', { ascending: false }).limit(500);

      // trocou de animal enquanto a consulta ia e voltava: a resposta velha não vale
      if (data && busca === buscaHistoricoRef.current) {
        setHistorico(data);
      }
    } catch (err) {
      console.error('Error fetching last weight:', err);
    }
  };

  useEffect(() => {
    if (isOpen && activeTenantId) {
      fetchAnimals();
      fetchTodayCount();
    }
  }, [isOpen, activeFarm, activeTenantId]);

  // reset or populate form
  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    setFormData({
      animal_id: initialData.animal_id || '',
      data_pesagem: initialData.data_pesagem || getTodayStr(),
      peso: initialData.peso?.toString() || '',
      ecc: initialData.ecc ?? null,
      observacao: initialData.observacao || '',
      tipo: initialData.tipo || 'ROTINA',
      em_jejum: !!initialData.em_jejum,
    });
    if (initialData.animal_id) {
      const animal = animals.find((a) => a.id === initialData.animal_id);
      if (animal) {
        setSearchQuery(animal.brinco);
        setAnimalSelected(animal);
      } else if (animals.length > 0 || !animalsLoading) {
        // A lista só traz animais ainda pesáveis (ativos da fazenda atual): a pesagem de um
        // animal vendido/abatido/de outra fazenda ficava com o animal em branco na edição.
        supabase
          .from('animais')
          .select('*')
          .eq('id', initialData.animal_id)
          .eq('tenant_id', activeTenantId)
          .maybeSingle()
          .then(({ data: animalDireto }: { data: any }) => {
            if (animalDireto) {
              setSearchQuery(animalDireto.brinco);
              setAnimalSelected(animalDireto);
            }
          });
      }
      // Sem isso, minDate/lastWeighing ficavam null em modo edição e a
      // trava de "data não pode ser anterior à última pesagem" ficava inerte.
      fetchLastWeight(initialData.animal_id, initialData.id);
    }
  }, [initialData, isOpen, animals, actionId]);

  // #8 — Ctrl+Enter shortcut
  useEffect(() => {
    const handleKey = (e: KeyboardEvent) => {
      if (!isOpen) {
        return;
      }
      if (e.ctrlKey && e.key === 'Enter') {
        e.preventDefault();
        const form = document.getElementById('weight-form-el') as HTMLFormElement;
        if (form) {
          form.requestSubmit();
        }
        return;
      }
      // Shift+Enter = "Salvar e Próximo" (anunciado no botão). No campo de
      // observações o Shift+Enter continua sendo quebra de linha.
      if (e.shiftKey && !e.ctrlKey && e.key === 'Enter') {
        const tag = (e.target as HTMLElement | null)?.tagName;
        if (tag === 'TEXTAREA') {
          return;
        }
        const btn = document.getElementById('weight-save-next-btn') as HTMLButtonElement | null;
        if (btn && !btn.disabled) {
          e.preventDefault();
          btn.click();
        }
      }
    };
    window.addEventListener('keydown', handleKey);
    return () => window.removeEventListener('keydown', handleKey);
  }, [isOpen]);

  const handleAnimalChange = (animal: any) => {
    setFormData({ ...formData, animal_id: animal.id });
    setAnimalSelected(animal);
    setHistorico(null);
    fetchLastWeight(animal.id);
    // #8 — focus peso after picking animal
    setTimeout(() => pesoInputRef.current?.focus(), 100);
  };

  const clearAnimal = () => {
    setFormData({ ...formData, animal_id: '' });
    setAnimalSelected(null);
    setSearchQuery('');
    buscaHistoricoRef.current++;
    setHistorico(null);
  };

  const minDate = useMemo(() => {
    // O servidor só barra data futura e anterior à entrada: pesagem histórica (anterior à última) é válida.
    const min = animalSelected?.data_entrada || animalSelected?.data_nascimento || '';
    return String(min).split('T')[0];
  }, [animalSelected]);

  /** Pesagem anterior à última já registrada: entra no histórico e não muda o peso atual. */
  const historica =
    !initialData &&
    !!historico?.[0]?.data_pesagem &&
    !!formData.data_pesagem &&
    formData.data_pesagem < String(historico[0].data_pesagem).split('T')[0];

  const handleSubmit = async (e: React.FormEvent, saveAndNext = false) => {
    e.preventDefault();

    // Validação 1: animal obrigatório
    if (!formData.animal_id) {
      showValidationAlert('⚠️ Por favor, selecione um animal válido usando o campo de busca.');
      return;
    }

    // Validação 2: data mínima
    if (minDate && formData.data_pesagem < minDate) {
      toast.error('⚠️ A data da pesagem não pode ser anterior à entrada do animal na fazenda.');
      return;
    }

    // Validação 3: limites de peso por categoria
    const pesoNum = Number(formData.peso);
    const limits = limitesDePesagem(
      animalSelected?.categoria,
      Number(lastWeighing?.peso) || null,
      animalSelected?.especie_id
    );
    if (!Number.isFinite(pesoNum) || pesoNum < limits.min || pesoNum > limits.max) {
      toast.error(
        `⚠️ Peso ${quantia(pesoNum)} kg fora do intervalo esperado para esta categoria (${limits.min}–${quantia(limits.max)} kg). Verifique o valor.`
      );
      return;
    }

    // Validação 4: confirmação obrigatória para variação extrema
    if (isTypoWarning && !weightConfirmed) {
      showValidationAlert('⚠️ Confirme que o peso está correto antes de salvar.');
      return;
    }

    // Já trava os botões: com sinal fraco a conferência demora e o segundo toque enviava de novo.
    setLoading(true);
    // Validação 5: pesagem duplicada no mesmo dia
    try {
      // Sem sinal não há o que conferir (a consulta tentaria por ~15 s); o servidor confere no envio.
      if (semSinalAgora()) {
        throw new Error('sem rede');
      }
      let dupQuery = supabase
        .from('pesagens')
        .select('id', { count: 'exact', head: true })
        .eq('tenant_id', activeTenantId)
        .eq('animal_id', formData.animal_id)
        .eq('data_pesagem', formData.data_pesagem);
      if (initialData?.id) {
        dupQuery = dupQuery.neq('id', initialData.id);
      }
      const { count: dupCount } = await dupQuery;

      if (dupCount && dupCount > 0) {
        // Oferece confirmação via toast custom com ação
        toast(
          (t) => (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}>
              <span style={{ fontWeight: 700, fontSize: '13px' }}>
                Já existe uma pesagem para este animal em{' '}
                {parseLocalDate(formData.data_pesagem)?.toLocaleDateString('pt-BR') ??
                  formData.data_pesagem}
                .
              </span>
              <span style={{ fontSize: '12px', color: '#94a3b8' }}>
                Deseja substituir o registro existente?
              </span>
              <div style={{ display: 'flex', gap: '8px' }}>
                <button
                  onClick={() => {
                    toast.dismiss(t.id);
                    // Busca o id existente e re-submete como edição
                    supabase
                      .from('pesagens')
                      .select('id')
                      .eq('tenant_id', activeTenantId)
                      .eq('animal_id', formData.animal_id)
                      .eq('data_pesagem', formData.data_pesagem)
                      .limit(1)
                      .then(({ data: existingRows }) => {
                        if (existingRows && existingRows[0]) {
                          const existingId = existingRows[0].id;
                          setLoading(true);
                          // O pai atualiza o registro existente (_replaceId). Se falhar, o
                          // painel permanece aberto e o rascunho é preservado.
                          Promise.resolve(onSubmit({ ...formData, _replaceId: existingId }))
                            .then(() => {
                              clearDraft();
                              fetchTodayCount();
                              resetForm(saveAndNext);
                              if (!saveAndNext) {
                                onClose();
                              }
                            })
                            .catch(() => {
                              /* erro já exibido pelo pai; mantém o painel aberto */
                            })
                            .finally(() => setLoading(false));
                        }
                      });
                  }}
                  style={{
                    flex: 1,
                    padding: '8px',
                    borderRadius: '8px',
                    background: 'hsl(0 84% 60%)',
                    color: 'white',
                    border: 'none',
                    fontWeight: 700,
                    cursor: 'pointer',
                    fontSize: '12px',
                  }}
                >
                  Substituir
                </button>
                <button
                  onClick={() => toast.dismiss(t.id)}
                  style={{
                    flex: 1,
                    padding: '8px',
                    borderRadius: '8px',
                    background: 'transparent',
                    border: '1px solid #334155',
                    color: '#94a3b8',
                    fontWeight: 700,
                    cursor: 'pointer',
                    fontSize: '12px',
                  }}
                >
                  Cancelar
                </button>
              </div>
            </div>
          ),
          {
            duration: 8000,
            style: { background: '#0f172a', color: '#f1f5f9', maxWidth: '340px' },
          }
        );
        setLoading(false);
        return;
      }
    } catch {
      /* noop — não bloqueia o save por falha de verificação */
    }

    try {
      await onSubmit(formData);
    } catch {
      // O pai já exibiu o erro (toast). Mantém o painel aberto e o rascunho intacto
      // para o usuário corrigir/tentar de novo, sem perder a digitação.
      setLoading(false);
      return;
    }
    clearDraft();
    // Atualiza o session history após salvar
    fetchTodayCount();
    if (saveAndNext) {
      resetForm(true); // mantém a data
    } else {
      resetForm();
      onClose();
    }
    setLoading(false);
  };

  /** Handler específico do botão "Salvar e Próximo" */
  const handleSaveAndNext = useCallback(
    (e: React.MouseEvent) => {
      e.preventDefault();
      const syntheticEvent = { preventDefault: () => {} } as React.FormEvent;
      handleSubmit(syntheticEvent, true);
    },
    [handleSubmit]
  );

  const filteredAnimals = animals.filter((a) =>
    a.brinco?.toLowerCase().includes(searchQuery.toLowerCase())
  );

  // derived weight metrics
  const lastWeightVal = Number(lastWeighing?.peso) || 0;
  const newWeightVal = Number(formData.peso) || 0;
  const hasWeight = !!formData.peso && !isNaN(newWeightVal) && newWeightVal > 0;
  const diff = hasWeight ? newWeightVal - lastWeightVal : 0;
  const percentChange = hasWeight && lastWeightVal > 0 ? (diff / lastWeightVal) * 100 : 0;
  // Limiares únicos (utils/zootecnia): >15% alerta, >30% exige confirmação
  const variationLevel = hasWeight && lastWeightVal > 0 ? classifyVariation(percentChange) : 'ok';
  const isTypoWarning = variationLevel === 'confirm';
  const isMildWarning = variationLevel === 'warn';

  // Meta e arrobas vêm do módulo zootécnico compartilhado
  const slaughterTarget = metaAbateKg(
    animalSelected?.raca,
    animalSelected?.sexo,
    pesoBoiGordo,
    animalSelected?.especie_id
  );
  const isSlaughterTargetReached = hasWeight && newWeightVal >= slaughterTarget;
  // Arrobas de peso vivo (informativo)
  const arrobasVivo = hasWeight ? arrobasVivas(newWeightVal, animalSelected?.especie_id) : null;

  const lastDateStr = lastWeighing?.data_pesagem;
  const currDateObj = parseLocalDate(formData.data_pesagem) ?? new Date();

  // GMD só existe com pesagem anterior em dia DIFERENTE (mesmo dia => sem GMD)
  // REB-34: par que mistura peso cheio e peso em jejum converte o cheio (GMD "ajustado").
  const parGmd = hasWeight
    ? gmdDoPar(
        {
          pesoAtual: newWeightVal,
          jejumAtual: !!formData.em_jejum,
          pesoAnterior: lastWeightVal,
          jejumAnterior: lastWeighing?.em_jejum === true,
          dataAtual: formData.data_pesagem,
          dataAnterior: lastDateStr,
        },
        quebraJejumPct
      )
    : { gmd: null, ajustado: false };
  const gmdRaw = lastWeightVal > 0 ? parGmd.gmd : null;
  const gmdAjustado = parGmd.ajustado;
  const gmd = gmdRaw ?? 0;

  let daysToSlaughter = 0;
  let slaughterDateStr = '';
  if (hasWeight && !isSlaughterTargetReached && gmd > 0.1) {
    daysToSlaughter = projectDaysToTarget(newWeightVal, slaughterTarget, gmd) ?? 0;

    if (daysToSlaughter > 0 && daysToSlaughter < 1000) {
      const predDate = new Date(currDateObj);
      predDate.setDate(predDate.getDate() + daysToSlaughter);
      slaughterDateStr = predDate.toLocaleDateString('pt-BR', { month: 'short', year: 'numeric' });
    }
  }

  // #3 — border color based on weight validation
  const getWeightBorderColor = () => {
    if (!hasWeight) {
      return 'hsl(var(--border))';
    }
    if (isTypoWarning) {
      return 'hsl(0 84% 60%)';
    }
    if (isMildWarning) {
      return 'hsl(38 92% 50%)';
    }
    return 'hsl(142 71% 45%)';
  };

  const getWeightGlow = () => {
    if (!hasWeight) {
      return 'none';
    }
    if (isTypoWarning) {
      return '0 0 0 3px hsl(0 84% 60% / 0.15)';
    }
    if (isMildWarning) {
      return '0 0 0 3px hsl(38 92% 50% / 0.15)';
    }
    return '0 0 0 3px hsl(142 71% 45% / 0.15)';
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      // "Salvar e próximo" mantém o painel aberto: só há o que perder se houver peso ou observação.
      dirty={initialData ? undefined : !!(formData.peso || formData.observacao)}
      title={initialData ? 'Editar Pesagem' : 'Nova Pesagem'}
      size="large"
      subtitle={
        initialData
          ? `Editando pesagem de ${parseLocalDate(initialData.data_pesagem)?.toLocaleDateString('pt-BR') ?? '—'} — Animal #${initialData.animais?.brinco ?? animalSelected?.brinco ?? ''}`
          : todayCount > 0
            ? `Registre o peso individual de um animal — ${todayCount} ${todayCount === 1 ? 'pesagem' : 'pesagens'} hoje`
            : 'Registre o peso individual de um animal.'
      }
      icon={Scale}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Pesagem'}
      customFooter={
        <>
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() => {
              clearDraft();
              onClose();
            }}
          >
            Cancelar
          </button>
          {/* Botão "Salvar e Próximo" — apenas em modo criação */}
          {!initialData && (
            <button
              type="button"
              id="weight-save-next-btn"
              className="btn-save-next"
              onClick={handleSaveAndNext}
              disabled={loading}
              title="Salva e abre próximo animal (Shift+Enter)"
            >
              <SkipForward size={16} />
              Salvar e Próximo
            </button>
          )}
          <button
            type="submit"
            className="primary-btn"
            disabled={loading || (isTypoWarning && !weightConfirmed)}
            style={{
              opacity: loading || (isTypoWarning && !weightConfirmed) ? 0.6 : 1,
              cursor: loading || (isTypoWarning && !weightConfirmed) ? 'not-allowed' : 'pointer',
            }}
          >
            {loading ? 'Salvando...' : initialData ? 'Salvar Alterações' : 'Salvar Pesagem'}
          </button>
        </>
      }
    >
      <>
        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">SEÇÃO 01</div>
            <h4 className="tauze-section-title">Dados da Pesagem</h4>
            {/* some quando a pessoa começa a preencher: trocar de janela perderia o digitado */}
            {onPesarLote &&
              !initialData &&
              !animalSelected &&
              !formData.peso &&
              !formData.observacao && (
                <p className="dica-do-formulario">
                  É um lote inteiro?{' '}
                  <button type="button" onClick={onPesarLote}>
                    Abrir pesagem em massa
                  </button>
                </p>
              )}
          </div>

          <div className="tauze-input-grid" style={{ gridTemplateColumns: '3fr 2fr 1.5fr' }}>
            {/* #1 — Chip + Search */}
            <div className="tauze-field-group" style={{ position: 'relative' }}>
              <label
                className="tauze-label"
                style={{ display: 'flex', alignItems: 'center', gap: '6px' }}
              >
                <Hash size={14} /> Selecionar Animal (Brinco)
              </label>

              {animalSelected ? (
                /* CHIP */
                <div
                  className="animal-chip animate-fade-in"
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    background: 'hsl(var(--brand) / 0.08)',
                    border: '1.5px solid hsl(var(--brand) / 0.3)',
                    borderRadius: '12px',
                    padding: '10px 14px',
                    cursor: 'default',
                  }}
                >
                  <div
                    style={{
                      width: '28px',
                      height: '28px',
                      borderRadius: '50%',
                      background: 'hsl(var(--brand))',
                      color: '#fff',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      fontSize: '11px',
                      fontWeight: 900,
                      flexShrink: 0,
                    }}
                  >
                    {animalSelected.brinco?.slice(0, 2).toUpperCase()}
                  </div>
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <div
                      style={{ fontWeight: 800, fontSize: '13px', color: 'hsl(var(--text-main))' }}
                    >
                      #{animalSelected.brinco}
                    </div>
                    {animalSelected.raca && (
                      <div
                        style={{
                          fontSize: '10px',
                          color: 'hsl(var(--text-muted))',
                          fontWeight: 600,
                        }}
                      >
                        {animalSelected.raca}
                        {animalSelected.categoria ? ` · ${animalSelected.categoria}` : ''}
                      </div>
                    )}
                  </div>
                  <button
                    type="button"
                    onClick={clearAnimal}
                    style={{
                      background: 'none',
                      border: 'none',
                      cursor: 'pointer',
                      color: 'hsl(var(--text-muted))',
                      padding: '2px',
                      borderRadius: '50%',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      flexShrink: 0,
                    }}
                    title="Remover animal"
                  >
                    <X size={14} />
                  </button>
                </div>
              ) : (
                /* SEARCH com Smart Session History + Portal dropdown */
                <div
                  className="autocomplete-wrapper"
                  style={{ position: 'relative', width: '100%' }}
                  ref={searchRef}
                >
                  <div
                    className="search-input-container"
                    style={{ position: 'relative', width: '100%' }}
                  >
                    <input
                      className="tauze-input"
                      id="animal-search-input"
                      ref={searchInputRef}
                      type="text"
                      placeholder={
                        animalsLoading
                          ? 'Carregando animais...'
                          : animals.length > 0
                            ? `Buscar por brinco... (${animals.length} disponíveis)`
                            : activeTenantId
                              ? 'Nenhum animal ativo nesta fazenda'
                              : 'Aguardando sessão...'
                      }
                      value={searchQuery}
                      onChange={(e) => {
                        setSearchQuery(e.target.value);
                        setShowDropdown(true);
                        if (searchInputRef.current) {
                          setDropdownRect(searchInputRef.current.getBoundingClientRect());
                        }
                      }}
                      onFocus={() => {
                        setShowDropdown(true);
                        if (searchInputRef.current) {
                          setDropdownRect(searchInputRef.current.getBoundingClientRect());
                        }
                        // Re-fetch se ainda estiver vazio (contexto pode ter chegado depois)
                        if (animals.length === 0 && activeTenantId && !animalsLoading) {
                          fetchAnimals();
                        }
                      }}
                      required={!formData.animal_id}
                      style={{ paddingRight: '36px', width: '100%', boxSizing: 'border-box' }}
                      autoComplete="off"
                    />
                    <Search
                      size={16}
                      style={{
                        position: 'absolute',
                        right: '12px',
                        top: '50%',
                        transform: 'translateY(-50%)',
                        color: 'hsl(var(--text-muted))',
                        pointerEvents: 'none',
                      }}
                    />
                  </div>

                  {/* Dropdown via portal para evitar clipping pelo SidePanel */}
                  {showDropdown &&
                    dropdownRect &&
                    createPortal(
                      <motion.div
                        ref={dropdownRef}
                        key="autocomplete-portal"
                        initial={{ opacity: 0, y: -6 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, y: -6 }}
                        transition={{ duration: 0.15 }}
                        className="autocomplete-dropdown"
                        style={{
                          position: 'fixed',
                          top: dropdownRect.bottom + 4,
                          left: dropdownRect.left,
                          width: dropdownRect.width,
                          maxHeight: '320px',
                          overflowY: 'auto',
                          background: 'hsl(var(--bg-card))',
                          border: '1px solid hsl(var(--border))',
                          borderRadius: '14px',
                          zIndex: 100000,
                          boxShadow: '0 16px 48px rgba(0,0,0,0.35)',
                          display: 'flex',
                          flexDirection: 'column',
                        }}
                      >
                        {/* Smart Session History: exibido quando campo está vazio */}
                        {!searchQuery && todayWeighedAnimals.length > 0 && (
                          <div className="session-history-section">
                            <div className="session-history-label">
                              <Clock size={11} />
                              Pesados hoje nesta sessão
                            </div>
                            {todayWeighedAnimals.map((p: any) => {
                              const brinco = p.animais?.brinco ?? '—';
                              const pesoReg = decimal(p.peso, 1);
                              const animalFromList = animals.find((a: any) => a.id === p.animal_id);
                              return (
                                <div
                                  key={p.animal_id}
                                  className="session-history-item"
                                  onClick={() => {
                                    if (animalFromList) {
                                      setSearchQuery(brinco);
                                      handleAnimalChange(animalFromList);
                                      setShowDropdown(false);
                                    }
                                  }}
                                >
                                  <div
                                    style={{ display: 'flex', alignItems: 'center', gap: '10px' }}
                                  >
                                    <div
                                      style={{
                                        width: '28px',
                                        height: '28px',
                                        borderRadius: '8px',
                                        background: 'hsl(var(--brand) / 0.12)',
                                        color: 'hsl(var(--brand))',
                                        display: 'flex',
                                        alignItems: 'center',
                                        justifyContent: 'center',
                                        fontSize: '10px',
                                        fontWeight: 900,
                                      }}
                                    >
                                      #{brinco?.slice(0, 2).toUpperCase()}
                                    </div>
                                    <div>
                                      <div
                                        style={{
                                          fontWeight: 800,
                                          fontSize: '13px',
                                          color: 'hsl(var(--text-main))',
                                        }}
                                      >
                                        #{brinco}
                                      </div>
                                      <div
                                        style={{
                                          fontSize: '10px',
                                          color: 'hsl(var(--text-muted))',
                                        }}
                                      >
                                        {p.animais?.raca ?? ''}
                                        {p.animais?.categoria ? ` · ${p.animais.categoria}` : ''}
                                      </div>
                                    </div>
                                  </div>
                                  <div style={{ textAlign: 'right' }}>
                                    <div
                                      style={{
                                        fontSize: '13px',
                                        fontWeight: 900,
                                        color: '#10b981',
                                      }}
                                    >
                                      {quantia(pesoReg)} kg
                                    </div>
                                    <span className="session-history-badge">Pesado hoje</span>
                                  </div>
                                </div>
                              );
                            })}
                          </div>
                        )}

                        {/* Lista de animais disponíveis */}
                        {(() => {
                          // Quando campo está vazio: exibir todos os animais não pesados hoje
                          // Quando campo tem texto: filtrar por brinco
                          const todayIds = new Set(
                            todayWeighedAnimals.map((p: any) => p.animal_id)
                          );
                          const listToShow =
                            searchQuery.length > 0
                              ? filteredAnimals
                              : animals.filter((a: any) => !todayIds.has(a.id));

                          if (listToShow.length === 0 && searchQuery.length > 0) {
                            return (
                              <div
                                style={{
                                  padding: '16px',
                                  color: 'hsl(var(--text-muted))',
                                  fontSize: '13px',
                                  fontWeight: 600,
                                  textAlign: 'center',
                                }}
                              >
                                Nenhum animal ativo com este brinco
                              </div>
                            );
                          }

                          if (listToShow.length === 0 && animals.length === 0) {
                            return (
                              <div
                                style={{
                                  padding: '16px',
                                  color: 'hsl(var(--text-muted))',
                                  fontSize: '13px',
                                  fontWeight: 600,
                                  textAlign: 'center',
                                }}
                              >
                                Nenhum animal ativo encontrado nesta fazenda
                              </div>
                            );
                          }

                          return (
                            <>
                              {!searchQuery && listToShow.length > 0 && (
                                <div
                                  style={{
                                    padding: '6px 16px 4px',
                                    fontSize: '10px',
                                    fontWeight: 700,
                                    color: 'hsl(var(--text-muted))',
                                    borderTop:
                                      todayWeighedAnimals.length > 0
                                        ? '1px solid hsl(var(--border) / 0.5)'
                                        : 'none',
                                  }}
                                >
                                  Todos os animais
                                </div>
                              )}
                              {listToShow.map((a: any, idx: number) => (
                                <div
                                  key={a.id}
                                  onClick={() => {
                                    setSearchQuery(a.brinco);
                                    handleAnimalChange(a);
                                    setShowDropdown(false);
                                  }}
                                  style={{
                                    padding: '12px 16px',
                                    cursor: 'pointer',
                                    display: 'flex',
                                    alignItems: 'center',
                                    justifyContent: 'space-between',
                                    borderBottom:
                                      idx < listToShow.length - 1
                                        ? '1px solid hsl(var(--border) / 0.5)'
                                        : 'none',
                                    transition: 'background 0.15s',
                                  }}
                                  className="autocomplete-option"
                                >
                                  <div
                                    style={{ display: 'flex', alignItems: 'center', gap: '12px' }}
                                  >
                                    <div
                                      style={{
                                        width: '32px',
                                        height: '32px',
                                        borderRadius: '8px',
                                        background: 'hsl(var(--brand) / 0.1)',
                                        color: 'hsl(var(--brand))',
                                        display: 'flex',
                                        alignItems: 'center',
                                        justifyContent: 'center',
                                        fontSize: '11px',
                                        fontWeight: 900,
                                      }}
                                    >
                                      #{a.brinco?.slice(0, 2).toUpperCase()}
                                    </div>
                                    <div>
                                      <div
                                        style={{
                                          fontWeight: 800,
                                          fontSize: '13px',
                                          color: 'hsl(var(--text-main))',
                                          display: 'flex',
                                          alignItems: 'center',
                                          gap: '6px',
                                        }}
                                      >
                                        #{a.brinco}
                                        {a.sexo && (
                                          <span
                                            style={{
                                              fontSize: '9px',
                                              fontWeight: 800,
                                              background:
                                                a.sexo === 'M' ||
                                                a.sexo === 'MACHO' ||
                                                a.sexo === 'm'
                                                  ? 'hsl(217 91% 60% / 0.12)'
                                                  : 'hsl(316 73% 69% / 0.12)',
                                              color:
                                                a.sexo === 'M' ||
                                                a.sexo === 'MACHO' ||
                                                a.sexo === 'm'
                                                  ? 'hsl(217 91% 60%)'
                                                  : 'hsl(316 73% 60%)',
                                              padding: '1px 5px',
                                              borderRadius: '4px',
                                            }}
                                          >
                                            {a.sexo === 'M' || a.sexo === 'MACHO' || a.sexo === 'm'
                                              ? '♂ Macho'
                                              : '♀ Fêmea'}
                                          </span>
                                        )}
                                      </div>
                                      <div
                                        style={{
                                          fontSize: '11px',
                                          color: 'hsl(var(--text-muted))',
                                          marginTop: '2px',
                                        }}
                                      >
                                        {a.raca || SEM_RACA}
                                        {a.categoria ? ` · ${a.categoria}` : ''}
                                      </div>
                                    </div>
                                  </div>
                                  {(a.peso_atual || a.peso_inicial) && (
                                    <span
                                      style={{
                                        fontSize: '13px',
                                        fontWeight: 900,
                                        color: '#10b981',
                                      }}
                                    >
                                      {Number(a.peso_atual || a.peso_inicial).toFixed(0)} kg
                                    </span>
                                  )}
                                </div>
                              ))}
                            </>
                          );
                        })()}
                      </motion.div>,
                      document.body
                    )}
                </div>
              )}
            </div>

            {/* #3 — Peso com validação visual e Arroba */}
            <div className="tauze-field-group">
              <label
                className="tauze-label"
                style={{ display: 'flex', alignItems: 'center', gap: '6px' }}
              >
                <Scale size={14} /> Novo Peso (kg)
              </label>
              <div style={{ position: 'relative', width: '100%' }}>
                <CampoNumero
                  className="tauze-input no-spin"
                  ref={pesoInputRef}
                  casas={1}
                  placeholder="0,0"
                  value={formData.peso}
                  onChange={(e) => setFormData({ ...formData, peso: e.target.value })}
                  required
                  style={{
                    paddingRight: '64px',
                    borderColor: getWeightBorderColor(),
                    boxShadow: getWeightGlow(),
                    transition: 'border-color 0.2s, box-shadow 0.2s',
                  }}
                />
                {arrobasVivo !== null && (
                  <div
                    className="animate-fade-in"
                    style={{
                      position: 'absolute',
                      right: '10px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '10px',
                      fontWeight: 800,
                      color: 'hsl(var(--brand))',
                      background: 'hsl(var(--brand)/0.1)',
                      padding: '3px 6px',
                      borderRadius: '6px',
                      pointerEvents: 'none',
                    }}
                  >
                    ~ {decimal(arrobasVivo, 1)} @PV
                  </div>
                )}
              </div>
              {hasWeight && !isTypoWarning && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '4px',
                    marginTop: '4px',
                    fontSize: '10px',
                    fontWeight: 700,
                    color: 'hsl(142 71% 45%)',
                  }}
                >
                  <CheckCircle2 size={11} />
                  Peso válido
                </div>
              )}
            </div>

            {/* Data */}
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Calendar size={14} /> Data da Pesagem
                {/* #5 — contador today */}
                {todayCount > 0 && (
                  <span
                    style={{
                      marginLeft: '8px',
                      fontSize: '9px',
                      fontWeight: 800,
                      background: 'hsl(var(--brand) / 0.1)',
                      color: 'hsl(var(--brand))',
                      padding: '1px 7px',
                      borderRadius: '20px',
                      border: '1px solid hsl(var(--brand) / 0.2)',
                    }}
                  >
                    {todayCount} hoje
                  </span>
                )}
              </label>
              <DateInput
                className="tauze-input"
                type="date"
                value={formData.data_pesagem}
                onChange={(e) => setFormData({ ...formData, data_pesagem: e.target.value })}
                min={minDate}
                max={getTodayStr()}
                required
              />
              {historica && (
                <span style={{ fontSize: '11px', color: '#b45309' }}>
                  Pesagem histórica: não muda o peso atual do animal.
                </span>
              )}
              {historico && animalSelected && !lastWeighing && (
                <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                  {historico.length > 0
                    ? 'Este animal não tem pesagem antes desta data: não há com o que comparar.'
                    : 'Primeira pesagem deste animal: o ganho por dia aparece a partir da segunda.'}
                </span>
              )}
            </div>
          </div>
        </section>

        {/* ── #6 — Performance Panel (animated slide-in) ── */}
        {lastWeighing && (
          <div
            className="performance-preview-card full-width animate-slide-panel"
            style={{
              background:
                'linear-gradient(135deg, hsl(var(--brand) / 0.08) 0%, hsl(var(--brand) / 0.02) 100%)',
              border: isTypoWarning
                ? '1.5px dashed hsl(0 84% 60%)'
                : isMildWarning
                  ? '1.5px dashed hsl(38 92% 50%)'
                  : '1.5px dashed hsl(var(--brand) / 0.3)',
              borderRadius: '20px',
              padding: '20px',
              marginBottom: '4px',
              gridColumn: 'span 4',
              boxShadow: 'inset 0 0 12px hsl(var(--brand) / 0.05)',
            }}
          >
            {/* Header */}
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                marginBottom: '16px',
                borderBottom: '1px solid hsl(var(--border) / 0.5)',
                paddingBottom: '12px',
              }}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  color: isTypoWarning ? 'hsl(0 84% 60%)' : 'hsl(var(--brand))',
                  fontWeight: 800,
                  fontSize: '12px',
                }}
              >
                <Activity size={16} style={{ animation: 'pulse 2s infinite' }} />
                <span>Painel de Performance Individual</span>
              </div>
              <span
                style={{
                  fontSize: '11px',
                  color: 'hsl(var(--text-muted))',
                  fontWeight: 700,
                  background: 'hsl(var(--bg-main))',
                  padding: '4px 10px',
                  borderRadius: '20px',
                  border: '1px solid hsl(var(--border))',
                }}
              >
                Intervalo:{' '}
                {(() => {
                  const lastDateStr = lastWeighing.data_pesagem;
                  if (!lastDateStr) {
                    return '--';
                  }
                  const diffRaw = daysBetween(lastDateStr, formData.data_pesagem);
                  if (diffRaw == null) {
                    return '--';
                  }
                  const diffDays = Math.max(0, diffRaw);
                  return `${diffDays} ${diffDays === 1 ? 'dia' : 'dias'}`;
                })()}
              </span>
            </div>

            {/* Stats grid */}
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: '20px' }}>
              {/* Peso Anterior */}
              <div
                className="preview-stat"
                style={{ borderRight: '1px solid hsl(var(--border) / 0.5)', paddingRight: '12px' }}
              >
                <span
                  className="p-label"
                  style={{
                    fontSize: '11px',
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                  }}
                >
                  Peso Anterior
                </span>
                <span
                  className="p-value"
                  style={{
                    fontSize: '24px',
                    fontWeight: 900,
                    color: 'hsl(var(--text-main))',
                    margin: '4px 0',
                    display: 'block',
                  }}
                >
                  {Number(lastWeighing.peso || 0).toLocaleString('pt-BR', {
                    maximumFractionDigits: 1,
                  })}{' '}
                  kg
                </span>
                <span
                  className="p-meta"
                  style={{ fontSize: '11px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}
                >
                  {lastWeighing.isInitial
                    ? 'Peso do cadastro'
                    : lastWeighing.data_pesagem
                      ? (parseLocalDate(lastWeighing.data_pesagem)?.toLocaleDateString('pt-BR') ??
                        'Sem data')
                      : 'Sem data'}
                </span>
                {/* #4 — sparkline */}
                <SparklineChart weightHistory={weightHistory} />
              </div>

              {/* Evolução */}
              <div
                className="preview-stat"
                style={{ borderRight: '1px solid hsl(var(--border) / 0.5)', paddingRight: '12px' }}
              >
                <span
                  className="p-label"
                  style={{
                    fontSize: '11px',
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                  }}
                >
                  Evolução
                </span>
                {hasWeight ? (
                  (() => {
                    const isPositive = diff >= 0;
                    return (
                      <>
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: '6px',
                            flexWrap: 'wrap',
                          }}
                        >
                          <span
                            className="p-value"
                            style={{
                              fontSize: '24px',
                              fontWeight: 900,
                              color: isPositive ? 'hsl(142 71% 45%)' : 'hsl(0 84% 60%)',
                              margin: '4px 0',
                            }}
                          >
                            {isPositive ? `+${decimal(diff, 2)}` : decimal(diff, 2)} kg
                          </span>
                          {isSlaughterTargetReached && (
                            <span
                              style={{
                                fontSize: '9px',
                                fontWeight: 900,
                                color: 'hsl(142 71% 45%)',
                                background: 'hsl(142 71% 45% / 0.1)',
                                padding: '2px 6px',
                                borderRadius: '6px',
                                textTransform: 'uppercase',
                                display: 'inline-flex',
                                alignItems: 'center',
                                gap: '3px',
                              }}
                            >
                              <Award size={10} /> 🏆 Abate
                            </span>
                          )}
                        </div>
                        <span
                          className="p-meta"
                          style={{
                            fontSize: '11px',
                            fontWeight: 700,
                            color: isPositive ? 'hsl(142 71% 45%)' : 'hsl(0 84% 60%)',
                          }}
                        >
                          {isPositive ? 'Ganho de Peso' : 'Perda de Peso'}
                          {percentChange !== 0 && (
                            <span style={{ marginLeft: '4px', opacity: 0.8 }}>
                              ({isPositive ? '+' : ''}
                              {decimal(percentChange, 1)}%)
                            </span>
                          )}
                        </span>
                      </>
                    );
                  })()
                ) : (
                  <>
                    <span
                      className="p-value"
                      style={{
                        fontSize: '22px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted) / 0.6)',
                        margin: '6px 0',
                        display: 'block',
                      }}
                    >
                      -- kg
                    </span>
                    <span
                      className="p-meta"
                      style={{ fontSize: '11px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}
                    >
                      Aguardando peso...
                    </span>
                  </>
                )}
              </div>

              {/* GMD */}
              <div className="preview-stat">
                <span
                  className="p-label"
                  style={{
                    fontSize: '11px',
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                  }}
                >
                  GMD Projetado
                </span>
                {hasWeight ? (
                  (() => {
                    if (gmdRaw === null) {
                      // Sem pesagem anterior, ou anterior no MESMO dia (ou posterior): não há GMD.
                      const sameDay =
                        !!lastDateStr &&
                        lastWeightVal > 0 &&
                        computeGmd(1, formData.data_pesagem, 1, lastDateStr, 1) === null &&
                        !!parseLocalDate(lastDateStr);
                      return (
                        <>
                          <span
                            className="p-value"
                            style={{
                              fontSize: '24px',
                              fontWeight: 900,
                              color: 'hsl(var(--text-main))',
                              margin: '4px 0',
                              display: 'block',
                            }}
                          >
                            --
                          </span>
                          <span
                            className="p-meta"
                            style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}
                          >
                            {sameDay ? 'Mesmo dia da pesagem anterior' : 'Sem data anterior'}
                          </span>
                        </>
                      );
                    }
                    if (isNaN(currDateObj.getTime())) {
                      return (
                        <span
                          className="p-meta"
                          style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}
                        >
                          Data inválida
                        </span>
                      );
                    }

                    let badgeColor = 'hsl(38 92% 50%)',
                      badgeBg = 'hsl(38 92% 50% / 0.1)',
                      rating = 'Regular';
                    if (isGmdImplausivel(gmd)) {
                      badgeColor = 'hsl(0 84% 60%)';
                      badgeBg = 'hsl(0 84% 60% / 0.1)';
                      rating = 'Improvável — confira peso/data';
                    } else if (gmdLevel(gmd) === 'high') {
                      badgeColor = 'hsl(142 71% 45%)';
                      badgeBg = 'hsl(142 71% 45% / 0.1)';
                      rating = 'Excelente';
                    } else if (gmd < 0) {
                      badgeColor = 'hsl(0 84% 60%)';
                      badgeBg = 'hsl(0 84% 60% / 0.1)';
                      rating = 'Perda Crítica';
                    } else if (gmdLevel(gmd) === 'low') {
                      badgeColor = 'hsl(38 92% 50%)';
                      badgeBg = 'hsl(38 92% 50% / 0.1)';
                      rating = 'Baixo Ganho';
                    }
                    return (
                      <>
                        <span
                          className="p-value"
                          style={{
                            fontSize: '24px',
                            fontWeight: 900,
                            color: 'hsl(var(--text-main))',
                            margin: '4px 0',
                            display: 'block',
                          }}
                        >
                          {decimal(gmd, 2)}{' '}
                          <span
                            style={{
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                            }}
                          >
                            kg/dia
                          </span>
                        </span>
                        {gmdAjustado && (
                          <span
                            title={textoGmdAjustado(quebraJejumPct)}
                            style={{
                              fontSize: '9px',
                              fontWeight: 800,
                              color: 'hsl(38 92% 40%)',
                              background: 'hsl(38 92% 50% / 0.12)',
                              borderRadius: '6px',
                              padding: '1px 6px',
                              cursor: 'help',
                              marginRight: '6px',
                            }}
                          >
                            ajustado
                          </span>
                        )}
                        <span
                          style={{
                            fontSize: '9px',
                            fontWeight: 900,
                            color: badgeColor,
                            background: badgeBg,
                            padding: '2px 8px',
                            borderRadius: '6px',
                            textTransform: 'uppercase',
                            display: 'inline-block',
                            marginTop: '2px',
                          }}
                        >
                          {rating}
                        </span>
                      </>
                    );
                  })()
                ) : (
                  <>
                    <span
                      className="p-value"
                      style={{
                        fontSize: '22px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted) / 0.6)',
                        margin: '6px 0',
                        display: 'block',
                      }}
                    >
                      -- kg/dia
                    </span>
                    <span
                      className="p-meta"
                      style={{ fontSize: '11px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}
                    >
                      Informe o peso acima
                    </span>
                  </>
                )}
              </div>
            </div>

            {/* Predição de Abate (Smart Card) */}
            {slaughterDateStr && (
              <div
                className="animate-fade-in"
                style={{
                  marginTop: '16px',
                  padding: '12px 14px',
                  background:
                    'linear-gradient(135deg, hsl(142 71% 45% / 0.1) 0%, hsl(142 71% 45% / 0.02) 100%)',
                  border: '1px solid hsl(142 71% 45% / 0.2)',
                  borderRadius: '12px',
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: '12px',
                }}
              >
                <div
                  style={{
                    width: '32px',
                    height: '32px',
                    borderRadius: '8px',
                    background: 'hsl(142 71% 45%)',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    flexShrink: 0,
                    color: 'white',
                  }}
                >
                  <Award size={18} />
                </div>
                <div>
                  <div
                    style={{
                      fontSize: '11px',
                      fontWeight: 800,
                      color: 'hsl(142 71% 45%)',
                      marginBottom: '4px',
                    }}
                  >
                    Predição de Abate ({quantia(slaughterTarget)} kg)
                  </div>
                  <div
                    style={{
                      fontSize: '12px',
                      color: 'hsl(var(--text-main))',
                      fontWeight: 600,
                      lineHeight: 1.4,
                    }}
                  >
                    Neste ritmo ({decimal(gmd, 2)} kg/dia), o animal estará pronto para o
                    frigorífico em{' '}
                    <strong style={{ color: 'hsl(142 71% 45%)' }}>
                      ~{quantos(daysToSlaughter, 'dia', 'dias')}
                    </strong>
                    . (Previsto: {slaughterDateStr})
                  </div>
                </div>
              </div>
            )}

            {/* Warning + confirmação obrigatória para variação extrema */}
            <AnimatePresence>
              {(isTypoWarning || isMildWarning) && (
                <motion.div
                  key="weight-warning"
                  initial={{ opacity: 0, height: 0 }}
                  animate={{ opacity: 1, height: 'auto' }}
                  exit={{ opacity: 0, height: 0 }}
                  transition={{ duration: 0.2 }}
                  style={{ overflow: 'hidden' }}
                >
                  <div
                    style={{
                      marginTop: '16px',
                      padding: '10px 14px',
                      background: isTypoWarning ? 'hsl(0 84% 60% / 0.08)' : 'hsl(38 92% 50% / 0.1)',
                      border: `1.5px solid ${isTypoWarning ? 'hsl(0 84% 60% / 0.3)' : 'hsl(38 92% 50% / 0.3)'}`,
                      borderRadius: '12px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '10px',
                      color: isTypoWarning ? 'hsl(0 84% 60%)' : 'hsl(38 92% 50%)',
                      fontSize: '11.5px',
                      fontWeight: 700,
                      lineHeight: 1.4,
                    }}
                  >
                    <AlertTriangle size={16} style={{ flexShrink: 0 }} />
                    <span>
                      <strong>Atenção:</strong>{' '}
                      {isTypoWarning ? 'Variação muito acentuada' : 'Variação moderada'} (
                      {percentChange > 0 ? '+' : ''}
                      {decimal(percentChange, 1)}%).{' '}
                      {isTypoWarning
                        ? 'Verifique se houve erro de digitação antes de salvar.'
                        : 'Confirme o peso antes de salvar.'}
                    </span>
                  </div>
                  {/* Checkbox de confirmação obrigatória — apenas para variação extrema (>30%) */}
                  {isTypoWarning && (
                    <label className="weight-confirm-row" htmlFor="weight-extreme-confirm">
                      <input
                        id="weight-extreme-confirm"
                        type="checkbox"
                        checked={weightConfirmed}
                        onChange={(e) => setWeightConfirmed(e.target.checked)}
                      />
                      <span>
                        Confirmo que o peso de <strong>{decimal(newWeightVal, 1)} kg</strong> está
                        correto e não é um erro de digitação.
                      </span>
                    </label>
                  )}
                </motion.div>
              )}
            </AnimatePresence>
          </div>
        )}

        <section className="tauze-form-section">
          <div className="tauze-section-header">
            <div className="tauze-section-badge">SEÇÃO 02</div>
            <h4 className="tauze-section-title">Condição e Observações</h4>
          </div>

          <div className="tauze-input-grid grid-col-2">
            {/* ── #7 — ECC Slider ── */}
            {/* REB-34: tipo da pesagem e condição */}
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="weight-tipo">
                Tipo da pesagem
              </label>
              <select
                id="weight-tipo"
                className="tauze-input"
                value={formData.tipo ?? 'ROTINA'}
                onChange={(e) => setFormData({ ...formData, tipo: e.target.value })}
              >
                {TIPOS_PESAGEM.map((t) => (
                  <option key={t.value} value={t.value}>
                    {t.label}
                  </option>
                ))}
              </select>
            </div>
            <div className="tauze-field-group" style={{ justifyContent: 'flex-end' }}>
              <label
                className="tauze-label"
                htmlFor="weight-jejum"
                title={`Peso em jejum ≈ peso cheio menos ${quebraJejumPct}% (quebra configurável em Configurações > Rebanho).`}
                style={{ display: 'flex', alignItems: 'center', gap: '8px', cursor: 'pointer' }}
              >
                <input
                  id="weight-jejum"
                  type="checkbox"
                  style={{ width: 'auto' }}
                  checked={!!formData.em_jejum}
                  onChange={(e) => setFormData({ ...formData, em_jejum: e.target.checked })}
                />
                Animal em jejum
              </label>
            </div>

            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label
                className="tauze-label"
                style={{ display: 'flex', alignItems: 'center', gap: '8px' }}
              >
                <TrendingUp size={14} />
                Escore de Condição Corporal (ECC)
                {formData.ecc != null && formData.ecc > 0 && (
                  <span
                    style={{
                      marginLeft: '4px',
                      fontSize: '10px',
                      fontWeight: 800,
                      color: eccLabels[formData.ecc]?.color,
                      background: eccLabels[formData.ecc]?.bg,
                      padding: '2px 8px',
                      borderRadius: '20px',
                      border: `1px solid ${eccLabels[formData.ecc]?.color}40`,
                    }}
                  >
                    {formData.ecc} — {eccLabels[formData.ecc]?.label}
                  </span>
                )}
                {(formData.ecc == null || formData.ecc === 0) && (
                  <span
                    style={{
                      fontSize: '10px',
                      color: 'hsl(var(--text-muted))',
                      fontWeight: 600,
                      marginLeft: '4px',
                    }}
                  >
                    (Opcional)
                  </span>
                )}
              </label>
              <div
                style={{ display: 'flex', alignItems: 'center', gap: '10px', paddingTop: '4px' }}
              >
                {[1, 2, 3, 4, 5].map((score) => (
                  <button
                    key={score}
                    type="button"
                    onClick={() =>
                      setFormData({ ...formData, ecc: formData.ecc === score ? null : score })
                    }
                    style={{
                      flex: 1,
                      padding: '10px 4px',
                      borderRadius: '12px',
                      border: '1.5px solid',
                      borderColor:
                        formData.ecc === score ? eccLabels[score].color : 'hsl(var(--border))',
                      background: formData.ecc === score ? eccLabels[score].bg : 'transparent',
                      color:
                        formData.ecc === score ? eccLabels[score].color : 'hsl(var(--text-muted))',
                      cursor: 'pointer',
                      fontSize: '11px',
                      fontWeight: 800,
                      display: 'flex',
                      flexDirection: 'column',
                      alignItems: 'center',
                      gap: '2px',
                      transition: 'all 0.15s ease',
                    }}
                  >
                    <span style={{ fontSize: '16px' }}>{score}</span>
                    <span
                      style={{
                        fontSize: '9px',
                        fontWeight: 700,
                      }}
                    >
                      {eccLabels[score].label}
                    </span>
                  </button>
                ))}
              </div>
            </div>

            {/* ── Observações + toggle ── */}
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <FileText size={14} /> Observações
              </label>
              <textarea
                className="tauze-input tauze-textarea"
                placeholder="Notas sobre a condição do animal... (Ctrl+Enter para salvar)"
                value={formData.observacao}
                onChange={(e) => setFormData({ ...formData, observacao: e.target.value })}
                rows={2}
              />
            </div>
          </div>
        </section>
      </>
    </SidePanel>
  );
};
