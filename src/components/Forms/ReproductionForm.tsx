import { quantia } from '../../utils/format';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { CampoTecnico } from './CampoTecnico';
import { useFormDraft } from '../../hooks/useFormDraft';
import { motion } from 'framer-motion';

import {
  Heart,
  Baby,
  Activity,
  Calendar,
  Beef,
  FileText,
  Hash,
  AlertTriangle,
  CalendarDays,
  Target,
  CheckCircle2,
  Syringe,
  ChevronRight,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { SearchableSelect } from './SearchableSelect';
import { AsyncSearchableSelect, type Option } from './AsyncSearchableSelect';
import { ConsumptionCart } from './ConsumptionCart';
import { toast } from 'react-hot-toast';
import { reproductionEventSchema } from '../../schemas/reproduction';
import {
  CriasDoParto,
  criasParaEnvio,
  erroDasCrias,
  novaCria,
  type CriaParto,
} from '../../pages/Bovinocultura/components/CriasDoParto';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { FILTRO_CATEGORIA_TOURO } from '../../utils/reproducao';
import {
  regrasDoAnimal,
  soDaEspecie,
  soQuemReproduz,
  usaMetasDoGado,
  palavraDoPapel,
} from '../../constants/especies';
import { STATUS_REBANHO_VIVO } from '../../utils/animalUtils';
import { hojeBrasilia } from '../../utils/date';
import { useConfirm } from '../../contexts/ConfirmContext';
import { CampoNumero } from '../Form/CampoNumero';

interface ReproductionFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  /** Sem `id` é lançamento novo que já abre preenchido. */
  initialData?: any;
  loading?: boolean;
  actionId?: number;
}

const todayLocalISO = () => hojeBrasilia();

export const ReproductionForm: React.FC<ReproductionFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  loading: propsLoading,
  actionId,
}) => {
  const { activeFarm, activeTenantId } = useTenant();
  const { applyFarmFilter, especieId } = useFarmFilter();
  const peloNome = !!regrasDoAnimal(especieId)?.identificaPeloNome;
  const nomeDoMacho = peloNome ? 'reprodutor' : palavraDoPapel('reprodutor', especieId);
  const { confirm } = useConfirm();
  const [animais, setAnimais] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const { diasGestacao, diasMinimosPosParto, idadeMinimaCoberturaMeses, pesoMinimoCoberturaKg } =
    useParametrosPecuaria();
  const [idadeMesesAnimal, setIdadeMesesAnimal] = useState<number | null>(null);
  const [pesoAnimal, setPesoAnimal] = useState<number | null>(null);
  const [racaAnimal, setRacaAnimal] = useState<string | null>(null);
  const [especieAnimal, setEspecieAnimal] = useState<string | null>(null);
  const regra = regrasDoAnimal(especieAnimal);
  const [faseAnimal, setFaseAnimal] = useState<string | null>(null);
  const [rotuloAnimal, setRotuloAnimal] = useState<string | undefined>(undefined);
  // Histórico recente da matriz (concluídos, não excluídos) p/ avisos de manejo.
  const [historicoAnimal, setHistoricoAnimal] = useState<
    Array<{ tipo_evento: string; resultado: string | null; data_evento: string }>
  >([]);

  const loadAnimais = async (inputValue: string): Promise<Option[]> => {
    try {
      // Status é gravado em MAIÚSCULAS pelo banco; comparar com 'vendido'/'morto'
      // (minúsculas) nunca excluía ninguém e animais que já saíram apareciam na lista.
      let query = supabase
        .from('animais')
        .select('id, brinco, nome, raca, sexo, categoria, fase_atual')
        .eq('tenant_id', activeTenantId)
        .not(
          'status',
          'in',
          '("VENDIDO","MORTO","ABATIDO","EXCLUIDO","EM_EMBARQUE","EM_TRANSITO","TRANSFERIDO","A_CHEGAR")'
        );

      // BOV-B-07: o sexo é filtrado NO SERVIDOR, antes do limite (senão os machos ocupam a lista).
      query = soQuemReproduz(soDaEspecie(applyFarmFilter(query), especieId), especieId).or(
        'sexo.ilike.f%,sexo.ilike.misto,categoria.ilike.vaca,categoria.ilike.novilha'
      );

      if (inputValue) {
        const termo = inputValue.replace(/[,()%*\\:"']/g, ' ').trim();
        // cavalo é achado pelo nome ou pela marca
        query =
          peloNome && termo
            ? query.or(`brinco.ilike.%${termo}%,nome.ilike.%${termo}%`)
            : query.ilike('brinco', `%${inputValue}%`);
      }

      const { data, error } = await query.order('brinco').limit(50);
      if (error) {
        throw error;
      }

      if (data) {
        return data.map((a) => ({
          value: a.id,
          label: `${a.brinco}${peloNome && a.nome && a.nome.trim().toUpperCase() !== a.brinco ? ` (${a.nome})` : ''} - ${a.raca || 'Sem Raça Especificada'}`,
        }));
      }
      return [];
    } catch (err) {
      console.error('Error fetching animals:', err);
      return [];
    }
  };

  const loadProtocolos = async (inputValue: string): Promise<Option[]> => {
    try {
      let query = supabase
        .from('protocolos_reprodutivos')
        .select('id, nome, tipo')
        .eq('tenant_id', activeTenantId)
        .eq('status', 'ativo'); // valor gravado pelo banco (era 'active' → lista sempre vazia)

      if (inputValue) {
        query = query.ilike('nome', `%${inputValue}%`);
      }

      const { data, error } = await query.limit(50);
      if (error) {
        throw error;
      }

      return (data || []).map((p) => ({
        value: p.nome, // using name for compatibility with existing schema/DB or id if we change DB
        label: p.nome,
      }));
    } catch (err) {
      console.error('Error fetching protocols:', err);
      return [];
    }
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `reproduction_form_${activeTenantId}`,
    initialState: {
      animal_id: '',
      tipo_evento: 'IATF',
      data_evento: todayLocalISO(),
      resultado: '',
      resultado_diagnostico: '',
      dias_gestacao: '',
      // Vazio = uma cria viva com brinco provisório (o padrão do parto).
      crias: [] as CriaParto[],
      cadastrar_crias: true,
      touro: '',
      touro_animal_id: '',
      metodo_cobertura: '',
      doadora_brinco: '',
      embriao_identificacao: '',
      ecc: '', // vazio = não avaliado (antes gravava "3" em todo evento)
      observacoes: '',
      status: 'completed', // o usuário lança o que JÁ aconteceu; "Agendado" é opção explícita
      tecnico: '',
      partida_semen: '',
      metodo_diagnostico: 'Palpação Retal',
      numero_fetos: 'Simples',
      retencao_placenta: false,
      dificuldade_parto: 1,
      teat_sealant: false,
      periodo_secagem: 60,
    },
    isOpen,
    isEditMode: !!initialData,
  });

  const [produtosAplicados, setProdutosAplicados] = useState<any[]>([]);
  const [produtosCarregados, setProdutosCarregados] = useState(false);

  React.useEffect(() => {
    if (!actionId) {
      return;
    } // Ignore on initial mount / refresh

    if (initialData) {
      setFormData({
        animal_id: initialData.animal_id || '',
        tipo_evento: initialData.tipo_evento || 'IATF',
        data_evento: initialData.data_evento || todayLocalISO(),
        // No banco o diagnóstico da palpação mora em `resultado`; antes a edição
        // de uma palpação "Vazia" reabria como "Prenha" (default do select).
        resultado: initialData.tipo_evento === 'Palpação' ? '' : initialData.resultado || '',
        resultado_diagnostico:
          initialData.tipo_evento === 'Palpação'
            ? initialData.resultado || ''
            : initialData.resultado_diagnostico || '',
        // O banco devolve número; o schema (zod) e os inputs trabalham com texto —
        // sem isso, TODA edição falhava na validação ("Expected string").
        dias_gestacao: initialData.dias_gestacao != null ? String(initialData.dias_gestacao) : '',
        crias: [],
        cadastrar_crias: true,
        touro: initialData.touro || '',
        touro_animal_id: initialData.touro_animal_id || '',
        metodo_cobertura: initialData.metodo_cobertura || '',
        doadora_brinco: initialData.doadora_brinco || '',
        embriao_identificacao: initialData.embriao_identificacao || '',
        ecc: initialData.ecc?.toString() || '',
        observacoes: initialData.observacoes || '',
        status: initialData.status || 'completed',
        tecnico: initialData.tecnico || '',
        partida_semen: initialData.partida_semen || '',
        metodo_diagnostico: initialData.metodo_diagnostico || 'Palpação Retal',
        numero_fetos: initialData.numero_fetos || 'Simples',
        retencao_placenta: initialData.retencao_placenta || false,
        dificuldade_parto: initialData.dificuldade_parto || 1,
        teat_sealant: initialData.teat_sealant || false,
        periodo_secagem: initialData.periodo_secagem ?? 60,
      });
      queueMicrotask(() => setProdutosAplicados(initialData.produtos || []));
    } else {
      queueMicrotask(() => setProdutosAplicados([]));
    }
    queueMicrotask(() => setProdutosCarregados(false));
  }, [initialData, isOpen, actionId]);

  // Edição de parto: traz as crias que ele cadastrou. Até carregar (ou se falhar), o parto é salvo
  // sem mexer nas crias.
  const [criasCarregadas, setCriasCarregadas] = useState(false);
  useEffect(() => {
    queueMicrotask(() => setCriasCarregadas(false));
    if (!isOpen || !initialData?.id || initialData.tipo_evento !== 'Parto' || !activeTenantId) {
      return;
    }
    let cancelado = false;
    supabase
      .from('animais')
      .select('id, brinco, nome, sexo, peso_inicial')
      .eq('tenant_id', activeTenantId)
      .eq('parto_evento_id', initialData.id)
      .is('deleted_at', null)
      .order('created_at')
      .then(({ data, error }) => {
        if (cancelado || error) {
          return;
        }
        const vivas: CriaParto[] = (data ?? []).map((a) => ({
          animal_id: a.id,
          vivo: true,
          sexo: a.sexo === 'F' ? 'Fêmea' : 'Macho',
          brinco: a.brinco,
          nome: a.nome,
          peso: a.peso_inicial ? String(a.peso_inicial) : '',
        }));
        const semCadastro = Math.max(0, (initialData.crias_vivas ?? 0) - vivas.length);
        const mortas = initialData.resultado === 'Natimorto' ? 0 : (initialData.crias_mortas ?? 0);
        setFormData((prev) => ({
          ...prev,
          crias: [
            ...vivas,
            ...Array.from({ length: semCadastro }, novaCria),
            ...Array.from({ length: mortas }, () => ({ ...novaCria(), vivo: false })),
          ],
          cadastrar_crias: semCadastro === 0,
        }));
        setCriasCarregadas(true);
      });
    return () => {
      cancelado = true;
    };
  }, [isOpen, initialData?.id, actionId, activeTenantId]);

  // Edição: carrega os fármacos JÁ aplicados neste evento (sanidade + baixa de estoque).
  // Só depois de carregar é seguro mandar a lista como substituição; se a leitura falhar,
  // o evento é salvo sem tocar nos fármacos existentes.
  useEffect(() => {
    if (!isOpen || !initialData?.id || !activeTenantId) {
      return;
    }
    let cancelado = false;
    (async () => {
      try {
        const ref = `%[REF:${initialData.id}]%`;
        const { data: aplic, error } = await supabase
          .from('sanidade')
          .select('produto_id, produto, sanidade_animais(quantidade_dose, valor_unitario_aplicado)')
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .like('observacao', ref);
        if (error) {
          throw error;
        }
        const { data: movs } = await supabase
          .from('movimentacoes_estoque')
          .select(
            'id, produto_id, deposito_id, tipo, origem_destino, quantidade, custo_unitario, produtos(nome)'
          )
          .eq('tenant_id', activeTenantId)
          .like('origem_destino', ref);
        const estornadas = new Set(
          (movs || [])
            .filter((m: any) => m.tipo === 'ENTRADA')
            .map((m: any) => /\[REFMOV:([0-9a-f-]+)\]/.exec(m.origem_destino || '')?.[1])
            .filter(Boolean)
        );
        const depositoPorProduto: Record<string, string> = {};
        (movs || [])
          .filter((m: any) => m.tipo === 'SAIDA' && !estornadas.has(m.id))
          .forEach((m: any) => {
            depositoPorProduto[m.produto_id] = m.deposito_id;
          });
        const itens = (aplic || []).map((s: any, i: number) => {
          const sa = Array.isArray(s.sanidade_animais) ? s.sanidade_animais[0] : s.sanidade_animais;
          return {
            id: `existente-${i}-${s.produto_id}`,
            produto_id: s.produto_id,
            nome: s.produto || 'Produto',
            quantidade: Number(sa?.quantidade_dose) || 1,
            unidade: 'un',
            custo_medio: Number(sa?.valor_unitario_aplicado) || 0,
            deposito_id: depositoPorProduto[s.produto_id] || '',
          };
        });
        // Sêmen sai do estoque sem linha de sanidade: entra na lista para não ser estornado ao salvar.
        const comSanidade = new Set(itens.map((i: any) => i.produto_id));
        (movs || [])
          .filter(
            (m: any) =>
              m.tipo === 'SAIDA' && !estornadas.has(m.id) && !comSanidade.has(m.produto_id)
          )
          .forEach((m: any) => {
            itens.push({
              id: `existente-mov-${m.id}`,
              produto_id: m.produto_id,
              nome: m.produtos?.nome || 'Produto',
              quantidade: Number(m.quantidade) || 1,
              unidade: 'un',
              custo_medio: Number(m.custo_unitario) || 0,
              deposito_id: m.deposito_id || '',
            });
          });
        if (!cancelado) {
          setProdutosAplicados(itens);
          setProdutosCarregados(true);
        }
      } catch (e) {
        console.error('Falha ao carregar fármacos do evento:', e);
      }
    })();
    return () => {
      cancelado = true;
    };
  }, [isOpen, initialData?.id, actionId, activeTenantId]);

  // Partidas de sêmen já usadas na fazenda, para escolher em vez de redigitar.
  const [partidas, setPartidas] = useState<string[]>([]);
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let cancelado = false;
    let q = supabase
      .from('eventos_reprodutivos')
      .select('partida_semen')
      .eq('tenant_id', activeTenantId)
      .not('partida_semen', 'is', null)
      .is('deleted_at', null)
      .order('data_evento', { ascending: false })
      .limit(200);
    q = soDaEspecie(applyFarmFilter(q), especieId);
    q.then(({ data }) => {
      if (!cancelado) {
        const vistos = new Set<string>();
        ((data as Array<{ partida_semen: string | null }>) || []).forEach((r) => {
          const v = (r.partida_semen ?? '').trim();
          if (v) {
            vistos.add(v);
          }
        });
        setPartidas([...vistos].slice(0, 50));
      }
    });
    return () => {
      cancelado = true;
    };
  }, [isOpen, activeTenantId]);

  // Touros cadastrados (animais machos da categoria Touro/Reprodutor) para sugestão no campo.
  const [touros, setTouros] = useState<Array<{ id: string; brinco: string; nome: string | null }>>(
    []
  );
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let cancelado = false;
    let q = supabase
      .from('animais')
      .select('id, brinco, nome')
      .eq('tenant_id', activeTenantId)
      .eq('sexo', 'M')
      .or(FILTRO_CATEGORIA_TOURO)
      .in('status', [...STATUS_REBANHO_VIVO])
      .is('deleted_at', null)
      .order('brinco')
      .limit(100);
    q = soDaEspecie(applyFarmFilter(q), especieId);
    q.then(({ data }) => {
      if (!cancelado) {
        setTouros((data as any[]) || []);
      }
    });
    return () => {
      cancelado = true;
    };
  }, [isOpen, activeTenantId]);

  // REP-12: avisa (não bloqueia) quando o touro escolhido não tem exame andrológico válido na data da cobertura.
  const [avisoAndrologico, setAvisoAndrologico] = useState<string | null>(null);
  useEffect(() => {
    const touroId = formData.touro_animal_id;
    if (!isOpen || !touroId) {
      queueMicrotask(() => setAvisoAndrologico(null));
      return;
    }
    let cancelado = false;
    void (async () => {
      const { data, error } = await supabase.rpc('touro_aviso_andrologico', {
        p_animal_id: touroId,
        p_data: formData.data_evento || null,
      });
      if (cancelado || error || !data) {
        return;
      }
      const r = data as { apto?: boolean; motivo?: string | null };
      setAvisoAndrologico(
        r.apto && !r.motivo ? null : (r.motivo ?? 'Touro sem exame andrológico válido.')
      );
    })();
    return () => {
      cancelado = true;
    };
  }, [isOpen, formData.touro_animal_id, formData.data_evento]);

  const [activeEtapa, setActiveEtapa] = useState('dados');
  // Ao (re)abrir o formulário volta para a 1ª etapa; antes um "Novo registro"
  // aparecia direto na etapa em que a edição anterior tinha sido fechada.
  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => setActiveEtapa('dados'));
    }
  }, [isOpen, actionId]);

  const ETAPAS_CONFIG = [
    { id: 'dados', label: '1. Dados do Evento', icon: Calendar, color: '#3b82f6' },
    { id: 'resultados', label: '2. Resultados', icon: Activity, color: '#10b981' },
    { id: 'produtos', label: '3. Fármacos', icon: Syringe, color: '#f59e0b' },
  ];

  const [aptidaoLeite, setAptidaoLeite] = useState(false);
  // Raça do animal selecionado — define a duração da gestação (previsão de parto).
  useEffect(() => {
    if (!formData.animal_id || !activeTenantId) {
      queueMicrotask(() => {
        setRacaAnimal(null);
        setEspecieAnimal(null);
        setFaseAnimal(null);
        setHistoricoAnimal([]);
      });
      return;
    }
    let cancelado = false;
    supabase
      .from('animais')
      .select('brinco, raca, especie_id, fase_atual, aptidao_id, data_nascimento, peso_atual')
      .eq('tenant_id', activeTenantId)
      .eq('id', formData.animal_id)
      .maybeSingle()
      .then(({ data }) => {
        if (cancelado) {
          return;
        }
        setRacaAnimal(data?.raca ?? null);
        setEspecieAnimal(data?.especie_id ?? null);
        setRotuloAnimal(
          data?.brinco ? `${data.brinco} - ${data.raca || 'Sem Raça Especificada'}` : undefined
        );
        setFaseAnimal((data as { fase_atual?: string | null } | null)?.fase_atual ?? null);
        setAptidaoLeite(data?.aptidao_id === 'leite');
        const nasc = data?.data_nascimento ? new Date(`${data.data_nascimento}T12:00:00`) : null;
        setIdadeMesesAnimal(
          nasc && !Number.isNaN(nasc.getTime())
            ? Math.floor((Date.now() - nasc.getTime()) / (30.4375 * 86400000))
            : null
        );
        setPesoAnimal(data?.peso_atual != null ? Number(data.peso_atual) : null);
      });
    let q = supabase
      .from('eventos_reprodutivos')
      .select('id, tipo_evento, resultado, data_evento')
      .eq('tenant_id', activeTenantId)
      .eq('animal_id', formData.animal_id)
      .is('deleted_at', null)
      .or('status.eq.completed,status.is.null')
      .order('data_evento', { ascending: false })
      .limit(30);
    if (initialData?.id) {
      q = q.neq('id', initialData.id);
    }
    q.then(({ data }) => {
      if (!cancelado) {
        setHistoricoAnimal((data as any[]) || []);
      }
    });
    return () => {
      cancelado = true;
    };
  }, [formData.animal_id, activeTenantId, initialData?.id]);

  const crias = formData.crias?.length ? formData.crias : [novaCria()];
  const isDadosDone = formData.animal_id.trim().length > 0;
  // "Concluída" depende do tipo: antes o diagnóstico vinha pré-selecionado e a
  // etapa 2 já aparecia como feita sem o usuário tocar em nada.
  const isResultadosDone =
    (formData.tipo_evento === 'IATF' && (formData.resultado !== '' || formData.touro !== '')) ||
    (formData.tipo_evento === 'Monta' && formData.touro !== '') ||
    (formData.tipo_evento === 'Parto' && formData.resultado !== '') ||
    (formData.tipo_evento === 'Palpação' && formData.resultado_diagnostico !== '') ||
    (formData.tipo_evento === 'Secagem' && String(formData.periodo_secagem ?? '') !== '');
  const isProdutosDone = produtosAplicados.length > 0;

  // Trocar o tipo do evento limpa os campos que só fazem sentido no tipo anterior.
  // Antes `resultado` (ex.: nome do protocolo) sobrevivia à troca e, numa Palpação,
  // era gravado como se fosse o diagnóstico.
  const handleTipoEventoChange = (tipo: string) => {
    setFormData((prev) => ({
      ...prev,
      tipo_evento: tipo,
      resultado: '',
      resultado_diagnostico: '',
      dias_gestacao: '',
      touro: tipo === 'IATF' || tipo === 'Monta' ? prev.touro : '',
      touro_animal_id: tipo === 'IATF' || tipo === 'Monta' ? prev.touro_animal_id : '',
      metodo_cobertura: '',
      doadora_brinco: '',
      embriao_identificacao: '',
      partida_semen: tipo === 'IATF' || tipo === 'Monta' ? prev.partida_semen : '',
      retencao_placenta: false,
      dificuldade_parto: 1,
    }));
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    const comCria =
      formData.tipo_evento === 'Parto' &&
      formData.resultado !== 'Aborto' &&
      formData.resultado !== 'Natimorto';
    const erroCria = comCria ? erroDasCrias(crias, especieAnimal) : null;
    if (erroCria) {
      toast.error(erroCria);
      return;
    }

    // Validar com Zod
    const result = reproductionEventSchema(regra?.toqueMaxDias ?? Infinity).safeParse(formData);

    if (!result.success) {
      // Exibir o primeiro erro encontrado
      // Zod 4: a lista de erros é `.issues` (`.errors` não existe e derrubava o
      // submit com TypeError — nenhuma mensagem de validação aparecia).
      const firstError = result.error.issues[0];
      toast.error(firstError?.message || 'Revise os campos do formulário.');
      return;
    }

    // Cobertura/inseminação em fêmea já prenha desperdiça sêmen/hormônio e pode
    // abortar a gestação (prostaglandina). Só bloqueia lançamento novo concluído.
    if (
      !initialData?.id &&
      formData.status === 'completed' &&
      (formData.tipo_evento === 'IATF' || formData.tipo_evento === 'Monta') &&
      faseAnimal === 'Prenha'
    ) {
      toast.error(
        'Esta matriz está registrada como Prenha. Lance um toque "Vazia" (ou parto/aborto) antes de uma nova cobertura.'
      );
      return;
    }

    // P1 (LIVE-26/37): parto e toque positivo com gestação impossível não passam em silêncio.
    if (!initialData?.id && formData.status === 'completed') {
      const diasDesde = (iso: string) =>
        Math.round(
          (new Date(`${formData.data_evento}T12:00:00`).getTime() -
            new Date(`${iso}T12:00:00`).getTime()) /
            86400000
        );
      const cobertura = historicoAnimal.find(
        (h) =>
          (h.tipo_evento === 'IATF' || h.tipo_evento === 'Monta') &&
          h.data_evento <= formData.data_evento
      );
      const diasCobertura = cobertura ? diasDesde(cobertura.data_evento) : null;

      // REP-05: sem cobertura e sem idade gestacional, o parto previsto sairia da data do toque.
      if (
        formData.tipo_evento === 'Palpação' &&
        formData.resultado_diagnostico === 'Prenha' &&
        !(parseInt(formData.dias_gestacao) > 0) &&
        (diasCobertura === null || diasCobertura > (regra?.coberturaAtePartoMaxDias ?? 0))
      ) {
        toast.error(
          'Esta matriz não tem cobertura registrada. Informe os dias de gestação vistos no toque para calcular o parto previsto.'
        );
        return;
      }

      if (formData.tipo_evento === 'Parto' && comCria) {
        // Menos de ~200 dias não é parto de bovino (aborto tardio ou natimorto: usar o resultado correto).
        const minimoDias = usaMetasDoGado(especieAnimal) ? 200 : (regra?.partoMinDias ?? 0);
        if (diasCobertura !== null && diasCobertura >= 0 && diasCobertura < minimoDias) {
          toast.error(
            concordar(
              `Parto ${diasCobertura} dia(s) após a última cobertura/IATF: a gestação dura cerca de ${diasGestacao(racaAnimal, especieAnimal) ?? 285} dias. Se a cria nasceu morta ou houve perda, escolha "Aborto" ou "Natimorto"; senão, corrija a data da cobertura.`
            )
          );
          return;
        }
        if (
          faseAnimal !== 'Prenha' &&
          !(await confirm({
            title: 'Matriz sem toque positivo',
            description:
              'Esta matriz não consta como Prenha (sem toque positivo registrado). Registrar o parto mesmo assim?',
            confirmText: 'Registrar o parto',
          }))
        ) {
          return;
        }
      }
    }

    // REP-18: monta de matriz abaixo da idade/peso mínimos pede confirmação (não bloqueia).
    if (!initialData?.id && formData.status === 'completed' && formData.tipo_evento === 'Monta') {
      const jovem = idadeMesesAnimal != null && idadeMesesAnimal < idadeMinimaCoberturaMeses;
      const leve =
        pesoMinimoCoberturaKg > 0 && pesoAnimal != null && pesoAnimal < pesoMinimoCoberturaKg;
      if (
        (jovem || leve) &&
        !(await confirm({
          title: 'Matriz abaixo do mínimo para cobertura',
          description: `${jovem ? `Matriz com ${idadeMesesAnimal} meses (mínimo ${idadeMinimaCoberturaMeses}). ` : ''}${leve ? `Matriz com ${quantia(pesoAnimal)} kg (mínimo ${pesoMinimoCoberturaKg}). ` : ''}Registrar a monta mesmo assim?`,
          confirmText: 'Registrar a monta',
        }))
      ) {
        return;
      }
    }

    setLoading(true);
    try {
      await onSubmit({
        ...formData,
        // Na edição, só manda as crias se conseguiu ler as que já existem.
        crias: comCria && (!initialData?.id || criasCarregadas) ? criasParaEnvio(crias) : null,
        data_parto_previsto: reproductionStats.prevPartoISO || null,
        produtos: produtosAplicados.filter((p) => p.produto_id),
        // Edição com os fármacos já carregados: a lista substitui a aplicação anterior.
        substituir_produtos: !!initialData?.id && produtosCarregados,
      });
      // Só descarta o rascunho depois de gravar: se der erro, o usuário não perde o que digitou.
      clearDraft();
    } catch {
      // O erro já é mostrado pelo toast da mutation; o formulário permanece aberto.
    } finally {
      setLoading(false);
    }
  };

  // --- REPRODUCTION ENGINE ---
  const reproductionStats = (() => {
    // Evita timezone shift criando a data com ano, mes, dia explicitamente
    const [year, month, day] = formData.data_evento.split('-').map(Number);
    let prevDataStr = '';
    let prevLabel = '';
    let prevPartoISO = '';
    let warningMsg = '';

    const toISO = (d: Date) =>
      `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

    const gestacao = diasGestacao(racaAnimal, especieAnimal);
    if (formData.tipo_evento === 'IATF' || formData.tipo_evento === 'Monta') {
      // Diagnóstico de gestação: ultrassom a partir de ~30 d; toque retal só ~60 d.
      const prevToque = new Date(year, month - 1, day);
      prevToque.setDate(prevToque.getDate() + (regra?.ultrassomDias ?? 30));
      prevDataStr = prevToque.toLocaleDateString('pt-BR');
      prevLabel = 'Diagnóstico (ultrassom) a partir de';

      // Parto esperado se já nascer desta cobertura (referência para o manejo).
      if (gestacao) {
        const prevParto = new Date(year, month - 1, day);
        prevParto.setDate(prevParto.getDate() + gestacao);
        prevPartoISO = toISO(prevParto);
      }
    } else if (formData.tipo_evento === 'Palpação' && formData.resultado_diagnostico === 'Prenha') {
      const diasG = parseInt(formData.dias_gestacao) || 0;
      if (diasG > 0 && gestacao) {
        // Parto = data DO DIAGNÓSTICO + (gestação da raça − dias já gestados).
        // Antes partia de HOJE, então um toque lançado retroativamente saía com
        // previsão errada (e diferente da exibida na lista).
        const prevParto = new Date(year, month - 1, day);
        const diasFaltantes = gestacao - diasG;
        prevParto.setDate(prevParto.getDate() + diasFaltantes);
        prevDataStr = prevParto.toLocaleDateString('pt-BR');
        prevPartoISO = toISO(prevParto);
        prevLabel = 'Previsão de Parto';
      }
    }

    const eccNum = parseFloat(formData.ecc);
    const diasAte = (iso: string) =>
      Math.round(
        (new Date(year, month - 1, day).getTime() - new Date(`${iso}T12:00:00`).getTime()) /
          86400000
      );
    const noPassado = historicoAnimal.filter((h) => h.data_evento <= formData.data_evento);
    const ultimoParto = noPassado.find(
      (h) => h.tipo_evento === 'Parto' && h.resultado !== 'Aborto'
    );
    const ultimaCobertura = noPassado.find(
      (h) => h.tipo_evento === 'IATF' || h.tipo_evento === 'Monta'
    );
    const avisos: string[] = [];
    const haDias = (d: number) => (d === 0 ? 'hoje' : d === 1 ? 'há 1 dia' : `há ${d} dias`);

    // REP-18: a monta natural também confere idade e peso mínimos (só avisa; touro a campo cobre sem pedir licença).
    if (formData.tipo_evento === 'Monta') {
      if (idadeMesesAnimal != null && idadeMesesAnimal < idadeMinimaCoberturaMeses) {
        avisos.push(
          `Matriz com ${idadeMesesAnimal} meses: abaixo da idade mínima para cobertura (${idadeMinimaCoberturaMeses} meses, configurada na fazenda).`
        );
      }
      if (pesoMinimoCoberturaKg > 0 && pesoAnimal != null && pesoAnimal < pesoMinimoCoberturaKg) {
        avisos.push(
          `Matriz com ${quantia(pesoAnimal)} kg: abaixo do peso mínimo para cobertura (${quantia(pesoMinimoCoberturaKg)} kg, configurado na fazenda).`
        );
      }
    }

    if (formData.tipo_evento === 'IATF' || formData.tipo_evento === 'Monta') {
      if (ultimoParto) {
        const d = diasAte(ultimoParto.data_evento);
        if (d >= 0 && d < diasMinimosPosParto) {
          avisos.push(
            `Parto ${haDias(d)}: abaixo do período de espera pós-parto (${quantos(diasMinimosPosParto, 'dia', 'dias')}, configurado na fazenda). Fertilidade reduzida.`
          );
        }
      }
      if (ultimaCobertura) {
        const d = diasAte(ultimaCobertura.data_evento);
        if (d >= 0 && d < 18) {
          avisos.push(
            `Já há cobertura/IATF registrada ${haDias(d)} (ciclo estral ≈ 21 dias). Possível lançamento duplicado.`
          );
        }
      }
    }
    if (formData.tipo_evento === 'Palpação' && formData.resultado_diagnostico === 'Prenha') {
      const informado = parseInt(formData.dias_gestacao) || 0;
      const desdeCobertura =
        informado > 0 ? informado : ultimaCobertura ? diasAte(ultimaCobertura.data_evento) : null;
      if (desdeCobertura !== null && desdeCobertura >= 0 && desdeCobertura < 28) {
        avisos.push(
          concordar(
            `Diagnóstico de prenhez com ${desdeCobertura} dia(s) de gestação: antes de ~28–30 dias (ultrassom) o resultado não é confiável.`
          )
        );
      }
    }
    if (formData.tipo_evento === 'Parto' && faseAnimal && faseAnimal !== 'Prenha') {
      avisos.push('Esta matriz não consta como Prenha. Confira se há toque positivo registrado.');
    }
    if (avisos.length > 0) {
      warningMsg = avisos.join(' ');
    }

    if (
      (formData.tipo_evento === 'IATF' || formData.tipo_evento === 'Monta') &&
      faseAnimal === 'Prenha'
    ) {
      warningMsg =
        'Esta matriz consta como Prenha. Confirme o diagnóstico antes de cobrir/inseminar de novo.';
    } else if (avisos.length > 0) {
      // já preenchido acima
    } else if (
      eccNum > 0 &&
      eccNum < 2.5 &&
      (formData.tipo_evento === 'IATF' || formData.tipo_evento === 'Monta')
    ) {
      warningMsg = 'Atenção: Matriz com ECC muito baixo. Alto risco de falha na concepção.';
    } else if (eccNum > 0 && eccNum > 4.5 && formData.tipo_evento === 'Parto') {
      warningMsg =
        'Matriz excessivamente gorda. Fique alerta para possível distocia (dificuldade de parto).';
    }

    return { prevDataStr, prevLabel, prevPartoISO, warningMsg, eccNum };
  })();

  return (
    <SidePanel
      size="xlarge"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData?.id ? 'Editar Evento Reprodutivo' : 'Novo Evento Reprodutivo'}
      subtitle={
        initialData?.id
          ? 'Atualize as informações do evento.'
          : 'Lance inseminações, toques ou partos.'
      }
      icon={Heart}
      loading={propsLoading || loading}
      submitLabel={initialData?.id ? 'Atualizar Evento' : 'Salvar Evento'}
    >
      {/* Em telas estreitas o menu de etapas vira uma faixa no topo (antes ocupava metade da largura). */}
      <style>{`
        @media (max-width: 640px) {
          .repro-wizard { flex-direction: column !important; gap: 12px !important; }
          .repro-wizard-nav { width: 100% !important; flex-direction: row !important; overflow-x: auto; }
          .repro-wizard-nav > button { flex: 1 1 0; min-width: 0; padding: 8px !important; }
          .repro-wizard-nav > button span { font-size: 12px !important; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
          .repro-wizard-nav > button svg:last-child { display: none; }
          .repro-wizard .grid-col-2, .repro-wizard .grid-col-3 { grid-template-columns: 1fr !important; gap: 14px !important; }
          .repro-wizard .tauze-field-group.span-2, .repro-wizard .tauze-field-group.span-3 { grid-column: auto !important; }
        }
      `}</style>
      <div className="repro-wizard" style={{ display: 'flex', gap: '24px' }}>
        {/* Left Sidebar - Phase Navigation */}
        <div
          className="repro-wizard-nav"
          style={{
            width: '220px',
            flexShrink: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: '8px',
          }}
        >
          {ETAPAS_CONFIG.map((et) => {
            let isCompleted = false;
            if (et.id === 'dados') {
              isCompleted = isDadosDone;
            }
            if (et.id === 'resultados') {
              isCompleted = isResultadosDone;
            }
            if (et.id === 'produtos') {
              isCompleted = isProdutosDone;
            }

            const isActive = activeEtapa === et.id;
            const Icon = et.icon;

            return (
              <button
                key={et.id}
                type="button"
                onClick={() => setActiveEtapa(et.id)}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                  padding: '12px',
                  borderRadius: '12px',
                  border: 'none',
                  background: isActive ? `${et.color}15` : 'transparent',
                  color: isActive ? et.color : 'hsl(var(--text-secondary))',
                  cursor: 'pointer',
                  textAlign: 'left',
                  fontWeight: isActive ? 700 : 500,
                  transition: 'all 0.2s',
                  boxShadow: isActive ? `inset 3px 0 0 ${et.color}` : 'none',
                }}
              >
                <div
                  style={{
                    width: '32px',
                    height: '32px',
                    borderRadius: '8px',
                    background: isCompleted
                      ? et.color
                      : isActive
                        ? `${et.color}30`
                        : 'hsl(var(--bg-main))',
                    color: isCompleted ? '#fff' : isActive ? et.color : 'hsl(var(--text-muted))',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  {isCompleted ? <CheckCircle2 size={16} /> : <Icon size={16} />}
                </div>
                <span style={{ fontSize: '13px', flex: 1 }}>{et.label}</span>
                {isActive && <ChevronRight size={16} opacity={0.5} />}
              </button>
            );
          })}
        </div>

        {/* Right Content Area */}
        <div
          style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: '16px' }}
        >
          <div
            style={{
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
                {ETAPAS_CONFIG.find((e) => e.id === activeEtapa)?.label}
              </h3>
              <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
                {activeEtapa === 'dados' && 'Informações básicas do manejo reprodutivo.'}
                {activeEtapa === 'resultados' && 'Preencha os resultados deste manejo.'}
                {activeEtapa === 'produtos' &&
                  'Informe os medicamentos ou hormônios aplicados neste manejo.'}
              </p>
            </div>

            {activeEtapa === 'dados' && (
              <motion.div
                initial={{ opacity: 0, y: 10 }}
                animate={{ opacity: 1, y: 0 }}
                style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
              >
                {reproductionStats.warningMsg && (
                  <div
                    role="alert"
                    style={{
                      padding: '12px 14px',
                      background: 'hsl(38 92% 50% / 0.1)',
                      border: '1px solid hsl(38 92% 50% / 0.3)',
                      borderRadius: '12px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '10px',
                      color: 'hsl(38 92% 40%)',
                    }}
                  >
                    <AlertTriangle size={18} style={{ flexShrink: 0 }} />
                    <span style={{ fontSize: '13px', fontWeight: 700 }}>
                      {reproductionStats.warningMsg}
                    </span>
                  </div>
                )}

                <div className="tauze-input-grid grid-col-3">
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Activity size={14} /> Tipo de Evento
                    </label>
                    <SearchableSelect
                      value={formData.tipo_evento}
                      onChange={(val: any) => handleTipoEventoChange(val)}
                      options={[
                        { value: `IATF`, label: `IATF / Inseminação` },
                        { value: `Palpação`, label: `Toque / Palpação` },
                        { value: `Parto`, label: `Parto` },
                        { value: `Monta`, label: `Monta Natural` },
                        // Secagem é manejo de leite: em corte o fim da lactação é a desmama.
                        ...(aptidaoLeite || formData.tipo_evento === 'Secagem'
                          ? [{ value: `Secagem`, label: `Secagem` }]
                          : []),
                      ]}
                    />
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Calendar size={14} /> Data do Evento
                    </label>
                    <input
                      className="tauze-input"
                      type="date"
                      value={formData.data_evento}
                      onChange={(e) => setFormData({ ...formData, data_evento: e.target.value })}
                      required
                    />
                    {reproductionStats.prevDataStr &&
                      (formData.tipo_evento === 'IATF' || formData.tipo_evento === 'Monta') && (
                        <span
                          style={{
                            fontSize: '11px',
                            color: 'hsl(var(--text-muted))',
                            marginTop: '4px',
                            display: 'block',
                          }}
                        >
                          <CalendarDays
                            size={12}
                            style={{
                              display: 'inline',
                              verticalAlign: 'middle',
                              marginRight: '2px',
                              color: 'hsl(var(--brand))',
                            }}
                          />
                          {reproductionStats.prevLabel}:{' '}
                          <strong style={{ color: 'hsl(var(--text-main))' }}>
                            {reproductionStats.prevDataStr}
                          </strong>
                        </span>
                      )}
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Activity size={14} /> Status
                    </label>
                    <SearchableSelect
                      value={formData.status}
                      onChange={(val: any) => setFormData({ ...formData, status: val })}
                      options={[
                        { value: `completed`, label: `Concluído` },
                        { value: `pending`, label: `Agendado` },
                        { value: `cancelled`, label: `Cancelado` },
                        { value: `draft`, label: `Em Andamento` },
                      ]}
                    />
                  </div>
                </div>

                <div className="tauze-input-grid grid-col-2">
                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <Activity size={14} /> Técnico / Inseminador Responsável
                    </label>
                    <CampoTecnico
                      value={formData.tecnico}
                      onChange={(tecnico) => setFormData({ ...formData, tecnico })}
                    />
                  </div>
                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <Beef size={14} /> Animal / Matriz
                    </label>
                    <AsyncSearchableSelect
                      value={formData.animal_id}
                      onChange={(val: any) => setFormData({ ...formData, animal_id: val })}
                      selectedLabel={rotuloAnimal}
                      loadOptions={loadAnimais}
                      defaultOptions={true}
                      placeholder={
                        peloNome
                          ? 'Busque pelo nome ou pela marca...'
                          : 'Busque pelo brinco ou ID...'
                      }
                    />
                  </div>
                  {formData.tipo_evento !== 'Secagem' && (
                    <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                      <label
                        className="tauze-label"
                        style={{
                          display: 'flex',
                          justifyContent: 'space-between',
                          alignItems: 'center',
                        }}
                      >
                        <span>
                          <Activity size={14} /> ECC (Escore de Condição Corporal)
                        </span>
                        <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                          1 (Magra) a 5 (Obesa), com meio ponto · opcional — clique de novo para
                          limpar
                        </span>
                      </label>
                      <div style={{ display: 'flex', gap: '8px', marginTop: '4px' }}>
                        {/* REP-13: escala de 1 a 5 com meio ponto (o campo do banco é numérico). */}
                        {[1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5, 5].map((val) => {
                          const rotulos: Record<number, string> = {
                            1: 'Caquética',
                            2: 'Magra',
                            3: 'Ideal',
                            4: 'Gorda',
                            5: 'Obesa',
                          };
                          const distancia = Math.abs(val - 3);
                          const score = {
                            val,
                            label: rotulos[val] ?? '',
                            color:
                              distancia >= 2 ? '#ef4444' : distancia >= 1 ? '#f97316' : '#22c55e',
                          };
                          const isSelected = formData.ecc === score.val.toString();
                          return (
                            <button
                              key={score.val}
                              type="button"
                              // clicar de novo no escore selecionado desmarca ("não avaliado")
                              onClick={() =>
                                setFormData({
                                  ...formData,
                                  ecc: isSelected ? '' : score.val.toString(),
                                })
                              }
                              style={{
                                flex: 1,
                                padding: '8px 4px',
                                borderRadius: '10px',
                                cursor: 'pointer',
                                transition: 'all 0.2s',
                                background: isSelected ? score.color : 'hsl(var(--bg-main))',
                                color: isSelected ? 'white' : 'hsl(var(--text-main))',
                                border: `1.5px solid ${isSelected ? score.color : 'hsl(var(--border))'}`,
                                display: 'flex',
                                flexDirection: 'column',
                                alignItems: 'center',
                                gap: '2px',
                              }}
                            >
                              <span
                                style={{
                                  fontWeight: 800,
                                  fontSize: Number.isInteger(score.val) ? '16px' : '13px',
                                }}
                              >
                                {String(score.val).replace('.', ',')}
                              </span>
                              <span
                                style={{
                                  fontSize: '10px',
                                  minHeight: '12px',
                                  opacity: isSelected ? 1 : 0.6,
                                  fontWeight: isSelected ? 700 : 500,
                                }}
                              >
                                {score.label}
                              </span>
                            </button>
                          );
                        })}
                      </div>
                    </div>
                  )}
                </div>
              </motion.div>
            )}

            {activeEtapa === 'resultados' && (
              <motion.div initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }}>
                {reproductionStats.warningMsg && (
                  <div
                    style={{
                      marginBottom: '16px',
                      padding: '12px 14px',
                      background: 'hsl(38 92% 50% / 0.1)',
                      border: '1px solid hsl(38 92% 50% / 0.3)',
                      borderRadius: '12px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '10px',
                      color: 'hsl(38 92% 40%)',
                    }}
                  >
                    <AlertTriangle size={18} style={{ flexShrink: 0 }} />
                    <span style={{ fontSize: '13px', fontWeight: 700 }}>
                      {reproductionStats.warningMsg}
                    </span>
                  </div>
                )}

                <div className="tauze-input-grid grid-col-2">
                  {/* ----- FORMULÁRIO MUTANTE: IATF / MONTA ----- */}
                  {(formData.tipo_evento === 'IATF' || formData.tipo_evento === 'Monta') && (
                    <>
                      {/* Protocolo hormonal só existe na IATF; a monta natural não usa. */}
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Activity size={14} /> Método da cobertura
                        </label>
                        <select
                          className="tauze-input"
                          aria-label="Método da cobertura"
                          value={formData.metodo_cobertura}
                          onChange={(e) =>
                            setFormData({ ...formData, metodo_cobertura: e.target.value })
                          }
                        >
                          <option value="">
                            {formData.tipo_evento === 'IATF'
                              ? 'IATF (padrão)'
                              : 'Monta natural (padrão)'}
                          </option>
                          {formData.tipo_evento === 'IATF' ? (
                            <>
                              <option value="IA">Inseminação por cio observado (IA)</option>
                              <option value="IATF">IATF</option>
                              <option value="TE">Transferência de embrião (TE)</option>
                              <option value="FIV">FIV</option>
                            </>
                          ) : (
                            <>
                              <option value="MONTA_NATURAL">Monta natural</option>
                              <option value="MONTA_CONTROLADA">Monta controlada</option>
                            </>
                          )}
                        </select>
                      </div>
                      {(formData.metodo_cobertura === 'TE' ||
                        formData.metodo_cobertura === 'FIV') && (
                        <>
                          <div className="tauze-field-group">
                            <label className="tauze-label">
                              <Hash size={14} /> Doadora (brinco) *
                            </label>
                            <input
                              className="tauze-input"
                              type="text"
                              placeholder="Brinco da doadora do embrião"
                              value={formData.doadora_brinco}
                              onChange={(e) =>
                                setFormData({ ...formData, doadora_brinco: e.target.value })
                              }
                            />
                            <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                              A matriz do lançamento é a RECEPTORA; a cria nasce com mãe = doadora.
                            </span>
                          </div>
                          <div className="tauze-field-group">
                            <label className="tauze-label">
                              <Hash size={14} /> Identificação do embrião (opcional)
                            </label>
                            <input
                              className="tauze-input"
                              type="text"
                              value={formData.embriao_identificacao}
                              onChange={(e) =>
                                setFormData({ ...formData, embriao_identificacao: e.target.value })
                              }
                            />
                          </div>
                        </>
                      )}
                      {formData.tipo_evento === 'IATF' && (
                        <div className="tauze-field-group">
                          <label className="tauze-label">
                            <Activity size={14} /> Protocolo Hormonal (opcional)
                          </label>
                          <AsyncSearchableSelect
                            value={formData.resultado}
                            onChange={(val: any) => setFormData({ ...formData, resultado: val })}
                            loadOptions={loadProtocolos}
                            defaultOptions={true}
                            placeholder="Busque o protocolo..."
                          />
                        </div>
                      )}
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Hash size={14} />{' '}
                          {peloNome ? 'Nome do Reprodutor' : `Nome do ${nomeDoMacho} (Reprodutor)`}
                        </label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder={`Escolha um ${nomeDoMacho} cadastrado ou digite o do sêmen...`}
                          list="repro-touros"
                          value={formData.touro}
                          onChange={(e) =>
                            setFormData({
                              ...formData,
                              touro: e.target.value,
                              touro_animal_id:
                                touros.find((t) => t.brinco === e.target.value)?.id ?? '',
                            })
                          }
                        />
                        <datalist id="repro-touros">
                          {touros.map((t) => (
                            <option key={t.brinco} value={t.brinco} label={t.nome || undefined} />
                          ))}
                        </datalist>
                        {avisoAndrologico && (
                          <span
                            role="alert"
                            style={{ fontSize: '11px', fontWeight: 700, color: 'hsl(38 92% 38%)' }}
                          >
                            ⚠ {avisoAndrologico} Você pode registrar mesmo assim.
                          </span>
                        )}
                        {touros.length === 0 && (
                          <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                            Nenhum {nomeDoMacho} cadastrado na fazenda; digite o nome do{' '}
                            {nomeDoMacho} do sêmen.
                          </span>
                        )}
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Hash size={14} /> Partida de Sêmen (Opcional)
                        </label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="Código do lote/partida..."
                          list="repro-partidas"
                          value={formData.partida_semen}
                          onChange={(e) =>
                            setFormData({ ...formData, partida_semen: e.target.value })
                          }
                        />
                        <datalist id="repro-partidas">
                          {partidas.map((p) => (
                            <option key={p} value={p} />
                          ))}
                        </datalist>
                      </div>
                    </>
                  )}

                  {/* ----- FORMULÁRIO MUTANTE: TOQUE / PALPAÇÃO ----- */}
                  {formData.tipo_evento === 'Palpação' && (
                    <>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Target size={14} /> Diagnóstico
                        </label>
                        <SearchableSelect
                          placeholder="Escolha o resultado"
                          value={formData.resultado_diagnostico}
                          onChange={(val: any) =>
                            setFormData({ ...formData, resultado_diagnostico: val })
                          }
                          options={[
                            { value: `Prenha`, label: `Prenha (Positivo)` },
                            { value: `Vazia`, label: `Vazia (Negativo)` },
                            { value: `Duvidosa`, label: `Duvidosa (Re-Toque)` },
                          ]}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Activity size={14} /> Método de Diagnóstico
                        </label>
                        <SearchableSelect
                          value={formData.metodo_diagnostico}
                          onChange={(val: any) =>
                            setFormData({ ...formData, metodo_diagnostico: val })
                          }
                          options={[
                            { value: `Palpação Retal`, label: `Palpação Retal` },
                            { value: `Ultrassonografia`, label: `Ultrassonografia` },
                            { value: `Exame Visual`, label: `Exame Visual` },
                          ]}
                        />
                      </div>
                      {formData.resultado_diagnostico === 'Prenha' && (
                        <>
                          <div className="tauze-field-group">
                            <label className="tauze-label">
                              <CalendarDays size={14} /> Dias de Gestação
                            </label>
                            <CampoNumero
                              casas={0}
                              className="tauze-input"
                              min={1}
                              max={regra?.toqueMaxDias}
                              placeholder="Ex: 45"
                              value={formData.dias_gestacao}
                              onChange={(e) =>
                                setFormData({ ...formData, dias_gestacao: e.target.value })
                              }
                            />
                            {reproductionStats.prevDataStr &&
                              formData.tipo_evento === 'Palpação' && (
                                <span
                                  style={{
                                    fontSize: '11px',
                                    color: 'hsl(var(--text-muted))',
                                    marginTop: '4px',
                                    display: 'block',
                                  }}
                                >
                                  <CalendarDays
                                    size={12}
                                    style={{
                                      display: 'inline',
                                      verticalAlign: 'middle',
                                      marginRight: '2px',
                                      color: 'hsl(var(--brand))',
                                    }}
                                  />
                                  {reproductionStats.prevLabel}:{' '}
                                  <strong style={{ color: 'hsl(var(--text-main))' }}>
                                    {reproductionStats.prevDataStr}
                                  </strong>
                                </span>
                              )}
                          </div>
                          <div className="tauze-field-group">
                            <label className="tauze-label">
                              <Baby size={14} /> Número de Fetos
                            </label>
                            <SearchableSelect
                              value={formData.numero_fetos}
                              onChange={(val: any) =>
                                setFormData({ ...formData, numero_fetos: val })
                              }
                              options={[
                                { value: `Simples`, label: `Único (Simples)` },
                                { value: `Gemelar`, label: `Gemelar` },
                                { value: `Múltiplo`, label: `Múltiplo` },
                              ]}
                            />
                          </div>
                        </>
                      )}
                    </>
                  )}

                  {/* ----- FORMULÁRIO MUTANTE: PARTO ----- */}
                  {formData.tipo_evento === 'Parto' && (
                    <>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Activity size={14} /> Condição do Parto
                        </label>
                        <SearchableSelect
                          value={formData.resultado}
                          onChange={(val: any) => setFormData({ ...formData, resultado: val })}
                          options={[
                            { value: `Normal`, label: `Normal (Eutócico)` },
                            { value: `Distocia`, label: `Complicado (Distocia)` },
                            { value: `Aborto`, label: `Aborto (perda antes do termo)` },
                            { value: `Natimorto`, label: `Natimorto (cria nasceu morta)` },
                          ]}
                        />
                      </div>
                      {formData.resultado !== 'Aborto' && (
                        <div className="tauze-field-group">
                          <label className="tauze-label">
                            <Activity size={14} /> Escore de Dificuldade do Parto
                          </label>
                          <SearchableSelect
                            value={formData.dificuldade_parto.toString()}
                            onChange={(val: any) =>
                              setFormData({ ...formData, dificuldade_parto: parseInt(val) })
                            }
                            options={[
                              { value: `1`, label: `1 - Fácil (Sem assistência)` },
                              { value: `2`, label: `2 - Moderado (Assistência leve)` },
                              { value: `3`, label: `3 - Difícil (Força mecânica necessária)` },
                              { value: `4`, label: `4 - Cirúrgico / Cesariana` },
                            ]}
                          />
                        </div>
                      )}
                      {formData.resultado !== 'Aborto' && formData.resultado !== 'Natimorto' && (
                        <>
                          {(!initialData?.id || criasCarregadas) && (
                            <CriasDoParto
                              crias={crias}
                              especieId={especieAnimal}
                              onChange={(v) => setFormData({ ...formData, crias: v })}
                              cadastrar={formData.cadastrar_crias !== false}
                              onCadastrar={(v) => setFormData({ ...formData, cadastrar_crias: v })}
                            />
                          )}
                          <div
                            className="tauze-field-group"
                            style={{ display: 'flex', alignItems: 'center' }}
                          >
                            <label
                              className="tauze-checkbox-container"
                              style={{
                                display: 'flex',
                                gap: '8px',
                                cursor: 'pointer',
                                fontSize: '13px',
                              }}
                            >
                              <input
                                type="checkbox"
                                checked={formData.retencao_placenta}
                                onChange={(e) =>
                                  setFormData({ ...formData, retencao_placenta: e.target.checked })
                                }
                                style={{
                                  accentColor: 'hsl(var(--brand))',
                                  width: '16px',
                                  height: '16px',
                                }}
                              />
                              Houve Retenção de Placenta?
                            </label>
                          </div>
                        </>
                      )}
                    </>
                  )}

                  {/* ----- FORMULÁRIO MUTANTE: SECAGEM ----- */}
                  {formData.tipo_evento === 'Secagem' && (
                    <>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <CalendarDays size={14} /> Período Esperado de Secagem (dias)
                        </label>
                        <CampoNumero
                          casas={0}
                          className="tauze-input"
                          placeholder="Ex: 60"
                          value={formData.periodo_secagem}
                          onChange={(e) =>
                            setFormData({ ...formData, periodo_secagem: Number(e.target.value) })
                          }
                        />
                      </div>
                      <div
                        className="tauze-field-group"
                        style={{ display: 'flex', alignItems: 'center' }}
                      >
                        <label
                          className="tauze-checkbox-container"
                          style={{
                            display: 'flex',
                            gap: '8px',
                            cursor: 'pointer',
                            fontSize: '13px',
                          }}
                        >
                          <input
                            type="checkbox"
                            checked={formData.teat_sealant}
                            onChange={(e) =>
                              setFormData({ ...formData, teat_sealant: e.target.checked })
                            }
                            style={{
                              accentColor: 'hsl(var(--brand))',
                              width: '16px',
                              height: '16px',
                            }}
                          />
                          Utilizou Selante de Teto (Teat Sealant)?
                        </label>
                      </div>
                    </>
                  )}
                  {/* ----- CAMPOS COMPARTILHADOS ----- */}

                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <FileText size={14} /> Observações
                    </label>
                    <textarea
                      className="tauze-input tauze-textarea"
                      placeholder="Notas adicionais sobre o procedimento..."
                      value={formData.observacoes}
                      onChange={(e) => setFormData({ ...formData, observacoes: e.target.value })}
                      rows={3}
                    />
                  </div>
                </div>
              </motion.div>
            )}

            {activeEtapa === 'produtos' && (
              <motion.div initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }}>
                <ConsumptionCart
                  items={produtosAplicados}
                  onChange={setProdutosAplicados}
                  title="Lista de Produtos"
                  subtitle="Itens serão deduzidos do estoque selecionado."
                  filterModule="bovinocultura_sanidade"
                  hideDeposit={false}
                  showHealthFields={true}
                />
              </motion.div>
            )}
          </div>
        </div>
      </div>
    </SidePanel>
  );
};
