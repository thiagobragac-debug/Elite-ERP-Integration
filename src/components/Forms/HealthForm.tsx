import { SEM_RACA } from '../../constants/livestock';
import { decimal } from '../../utils/format';
import { concordar, quantos } from '../../lib/concordar';
import { showValidationAlert } from '../../utils/validationAlert';
import {
  criaReforco,
  ehProcedimento,
  normalizarTipoManejo,
  tiposDeManejoForm,
} from '../../constants/sanidade';
import { getTodayStr, hojeBrasilia } from '../../utils/date';
import {
  addDaysISO,
  calcLiberacaoCarencia,
  parseDoseNumeric,
  parseLocalDate,
} from '../../utils/zootecnia';
import React, { useState, useEffect, useMemo } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';
import './HealthForm.css';

import {
  HeartPulse,
  Calendar,
  Search,
  FlaskConical,
  Stethoscope,
  Clock,
  Layers,
  Activity,
  FileText,
  Hash,
  AlertCircle,
  ShieldAlert,
  BellRing,
  UserCheck,
  X,
  ChevronRight,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { useQuery } from '@tanstack/react-query';
import { SearchableSelect } from './SearchableSelect';
import { ConsumptionCart, type ConsumptionTarget } from './ConsumptionCart';
import { CampoReceituario, useExigeVeterinario } from './ReservaReceitaCampos';
import { CampoTecnico } from './CampoTecnico';
import { CasoClinicoBloco, CASO_VAZIO, type CasoClinicoValor } from './CasoClinicoBloco';
import { ItemCalendarioCampo } from './ItemCalendarioCampo';
import { useTenant } from '../../contexts/TenantContext';
import { soDaEspecie } from '../../constants/especies';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { supabase } from '../../lib/supabase';
import { lerTudo, fetchAllRows, lerPorIds } from '../../utils/supabasePaging';
import { useConfirm } from '../../contexts/ConfirmContext';
import toast from 'react-hot-toast';
import { erroDaDose } from '../../utils/dose';
import { CampoNumero, CampoMoeda } from '../Form/CampoNumero';

interface HealthFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  loading?: boolean;
  actionId?: number;
}

/** Pesagem mais velha que isso deixa a dose por kg duvidosa (BOV-B-14). */
const LIMITE_DIAS_PESAGEM = 60;

/** Quantos animais estão com a última pesagem acima do limite e a maior defasagem (em dias). */
const diasDefasagemPesagem = (datas: unknown[]): { qtd: number; diasMax: number } | null => {
  const hoje = Date.now();
  let qtd = 0;
  let diasMax = 0;
  datas.forEach((d) => {
    const t = d ? new Date(String(d)).getTime() : NaN;
    const dias = Number.isFinite(t) ? Math.floor((hoje - t) / 86400000) : Infinity;
    if (dias > LIMITE_DIAS_PESAGEM) {
      qtd += 1;
      diasMax = Math.max(diasMax, dias);
    }
  });
  return qtd > 0 ? { qtd, diasMax } : null;
};

export const HealthForm: React.FC<HealthFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter, especieId } = useFarmFilter();
  const tiposDoForm = tiposDeManejoForm(especieId);
  const [activeEtapa, setActiveEtapa] = useState('contexto');
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `health_form_${activeTenantId}`,
    initialState: {
      tipo: 'vacina',
      titulo: '',
      animal_id: '',
      lote_id: '',
      data_manejo: getTodayStr(),
      produto: '',
      produto_id: '',
      dose: '',
      via_aplicacao: 'IM',
      local_aplicacao: '',
      carencia_abate_dias: '',
      carencia_leite_dias: '',
      reforco_dias: '',
      veterinario: '',
      custo_servico: '',
      prestador_id: '',
      aplicador: '',
      temperatura_aplicacao: '',
      data_revisao: '',
      receituario: '',
      lote_produto: '',
      validade_produto: '',
      observacao: '',
      status: 'REALIZADO',
    },
    isOpen,
    isEditMode: !!initialData,
  });

  const { confirm } = useConfirm();
  const [loading, setLoading] = useState(false);
  // SAN-25: conta a pagar do custo de serviço (só em manejo já salvo).
  const [contaGerada, setContaGerada] = useState<{ sid: string; cp: string } | null>(null);
  const [vencimentoCp, setVencimentoCp] = useState('');
  // C-06: no lançamento novo a conta nasce junto. null = vence na data do manejo; '' = não lançar.
  const [vencimentoNovo, setVencimentoNovo] = useState<string | null>(null);
  const [gerandoCp, setGerandoCp] = useState(false);
  const contaPagarId =
    (initialData as any)?.conta_pagar_id ??
    (contaGerada && contaGerada.sid === initialData?.id ? contaGerada.cp : null);
  const gerarContaPagar = async () => {
    if (!initialData?.id || !vencimentoCp) {
      toast.error('Informe o vencimento.');
      return;
    }
    setGerandoCp(true);
    const { data, error } = await (supabase as any).rpc('sanidade_gerar_conta_pagar', {
      p_sanidade_id: initialData.id,
      p_vencimento: vencimentoCp,
    });
    setGerandoCp(false);
    if (error) {
      toast.error(error.message);
      return;
    }
    setContaGerada({ sid: initialData.id, cp: String(data) });
    toast.success('Conta a pagar gerada no financeiro.');
  };
  // FIN-06: a conta do serviço só se desfaz por aqui (o Financeiro recusa excluir título com origem).
  const [contaDesfeita, setContaDesfeita] = useState<string | null>(null);
  const temConta = !!contaPagarId && contaPagarId !== contaDesfeita;
  const desfazerContaPagar = async () => {
    if (!initialData?.id) {
      return;
    }
    const ok = await confirm({
      title: 'Desfazer a conta a pagar',
      description:
        'A conta a pagar deste serviço será cancelada no Financeiro. Depois você pode corrigir o valor e gerar outra.',
      confirmText: 'Desfazer conta',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    setGerandoCp(true);
    const { error } = await (supabase as any).rpc('sanidade_desfazer_conta_pagar', {
      p_sanidade_id: initialData.id,
    });
    setGerandoCp(false);
    if (error) {
      toast.error(String(error.message).replace(/^[A-Z_]{5,}:\s*/, ''));
      return;
    }
    setContaDesfeita(contaPagarId);
    toast.success('Conta a pagar do serviço cancelada.');
  };
  // Manejo já realizado: o estoque, o custo e a carência já foram lançados com este produto, dose e
  // alvo. Trocar qualquer um deles na edição desencontraria tudo (SAN-01) — o servidor também recusa.
  const travadoRealizado = !!initialData && initialData.status === 'REALIZADO';
  const AVISO_TRAVADO =
    'Para trocar produto, dose ou alvo: exclua o manejo (o estoque é estornado) e lance de novo.';

  const [animals, setAnimals] = useState<any[]>([]);
  const [lots, setLots] = useState<any[]>([]);
  const [animalSearchQuery, setAnimalSearchQuery] = useState('');
  const [loteSearchQuery, setLoteSearchQuery] = useState('');
  const [showAnimalDropdown, setShowAnimalDropdown] = useState(false);
  const [showLoteDropdown, setShowLoteDropdown] = useState(false);
  const [animalSelected, setAnimalSelected] = useState<any>(null);
  const [loteSelected, setLoteSelected] = useState<any>(null);

  const [availableProducts, setAvailableProducts] = useState<any[]>([]);
  const [showProductDropdown, setShowProductDropdown] = useState(false);
  const [produtosAplicados, setProdutosAplicados] = useState<any[]>([]);
  // SAN-06 / SAN-08: vínculos opcionais do manejo (item do calendário e caso clínico).
  const [calItemId, setCalItemId] = useState('');
  const [caso, setCaso] = useState<CasoClinicoValor>(CASO_VAZIO);

  // Temporary inputs for adding a product
  const [tempProduct, setTempProduct] = useState<any>(null);
  const [tempProductName, setTempProductName] = useState('');
  const [tempDose, setTempDose] = useState('');
  const [tempVia, setTempVia] = useState('IM');
  const [tempLocal, setTempLocal] = useState('');
  const [tempCarenciaAbate, setTempCarenciaAbate] = useState('');
  const [tempCarenciaLeite, setTempCarenciaLeite] = useState('');

  const animalSearchRef = React.useRef<HTMLDivElement>(null);
  const loteSearchRef = React.useRef<HTMLDivElement>(null);
  const productSearchRef = React.useRef<HTMLDivElement>(null);

  // Close dropdown on outside click
  React.useEffect(() => {
    const handleClickOutside = (e: MouseEvent) => {
      if (animalSearchRef.current && !animalSearchRef.current.contains(e.target as Node)) {
        setShowAnimalDropdown(false);
      }
      if (loteSearchRef.current && !loteSearchRef.current.contains(e.target as Node)) {
        setShowLoteDropdown(false);
      }
      if (productSearchRef.current && !productSearchRef.current.contains(e.target as Node)) {
        setShowProductDropdown(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  const fetchAnimalsAndLots = async () => {
    try {
      if (!activeTenantId) {
        return;
      }

      // 1. Fetch Animals — BOV-B-11: todas as páginas (o PostgREST corta em 1.000 linhas).
      const animalData = await fetchAllRows<any>((from, to) =>
        soDaEspecie(
          applyFarmFilter(
            supabase
              .from('animais')
              .select('id, brinco, raca, categoria, sexo, peso_atual, data_ultima_pesagem')
              .eq('tenant_id', activeTenantId)
              // Animais em QUARENTENA também recebem manejo sanitário (é o caso típico).
              .or('status.ilike.ativo,status.ilike.quarentena')
              .is('deleted_at', null)
          ),
          especieId
        )
          .order('id')
          .range(from, to)
      );
      setAnimals(animalData);

      // 2. Fetch Lots
      const { data: loteData } = await soDaEspecie(
        applyFarmFilter(
          supabase
            .from('lotes')
            .select('id, nome, status')
            .eq('tenant_id', activeTenantId)
            .ilike('status', 'ativo')
        ),
        especieId
      );
      if (loteData) {
        setLots(loteData);
      }

      // 3. Fetch Products from inventory
      const { data: prodData } = await lerTudo<any>(
        applyFarmFilter(
          supabase
            .from('produtos')
            .select(
              'id, nome, unidade, custo_medio, ean, marca, categoria_id, carencia_abate_dias, carencia_leite_dias'
            )
            .eq('tenant_id', activeTenantId)
            .eq('is_storable', true)
            .is('deleted_at', null)
            .order('nome')
            .order('id')
        )
      );
      if (prodData) {
        setAvailableProducts(prodData);
      }
    } catch (err) {
      console.error('Error fetching animals or lots or products:', err);
    }
  };

  React.useEffect(() => {
    if (isOpen && activeTenantId) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      fetchAnimalsAndLots();
    }
  }, [isOpen, activeTenantId]);

  React.useEffect(() => {
    if (!actionId) {
      return;
    } // Ignore on initial mount / refresh
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setActiveEtapa('contexto');
    setAnimalSelected(null);
    setLoteSelected(null);
    setAnimalSearchQuery('');
    setLoteSearchQuery('');
    setProdutosAplicados([]);
    setCalItemId('');
    setCaso(CASO_VAZIO);
    setTempProductName('');
    setTempDose('');
    setTempVia('IM');
    setTempLocal('');
    setTempCarenciaAbate('');
    setTempCarenciaLeite('');
    setTempProduct(null);

    if (initialData) {
      setFormData({
        tipo: normalizarTipoManejo(initialData.tipo) || 'vacina',
        titulo: initialData.titulo || '',
        animal_id: initialData.animal_id || '',
        lote_id: initialData.lote_id || '',
        data_manejo: initialData.data_manejo || hojeBrasilia(),
        produto: initialData.produto || '',
        produto_id: initialData.produto_id || '',
        dose: initialData.dose || '',
        via_aplicacao: initialData.via_aplicacao || 'IM',
        local_aplicacao: initialData.local_aplicacao || '',
        carencia_abate_dias: initialData.carencia_abate_dias?.toString() || '',
        carencia_leite_dias: initialData.carencia_leite_dias?.toString() || '',
        reforco_dias: initialData.reforco_dias?.toString() || '',
        veterinario: initialData.veterinario || '',
        custo_servico: initialData.custo_servico ? String(initialData.custo_servico) : '',
        prestador_id: initialData.prestador_id || '',
        aplicador: initialData.aplicador || '',
        temperatura_aplicacao: initialData.temperatura_aplicacao || '',
        data_revisao: initialData.data_revisao || '',
        receituario: initialData.receituario || '',
        lote_produto: initialData.lote_produto || '',
        validade_produto: initialData.validade_produto || '',
        observacao: initialData.observacao || '',
        status: initialData.status || 'REALIZADO',
      });
      if (initialData.produto) {
        setProdutosAplicados([
          {
            id: Date.now().toString(),
            produto: initialData.produto,
            nome: initialData.produto,
            produto_id: initialData.produto_id || null,
            dose: initialData.dose || '',
            quantidade: initialData.dose ? parseDoseNumeric(initialData.dose) : '',
            via_aplicacao: initialData.via_aplicacao || 'IM',
            local_aplicacao: initialData.local_aplicacao || '',
            carencia_abate_dias: initialData.carencia_abate_dias || 0,
            carencia_leite_dias: initialData.carencia_leite_dias || 0,
            custo_total: initialData.custo || 0,
          },
        ]);
      }
    } else {
      setFormData({
        tipo: 'vacina',
        titulo: '',
        animal_id: '',
        lote_id: '',
        data_manejo: hojeBrasilia(),
        produto: '',
        produto_id: '',
        dose: '',
        via_aplicacao: 'IM',
        local_aplicacao: '',
        carencia_abate_dias: '',
        carencia_leite_dias: '',
        reforco_dias: '',
        veterinario: '',
        custo_servico: '',
        prestador_id: '',
        aplicador: '',
        temperatura_aplicacao: '',
        data_revisao: '',
        receituario: '',
        lote_produto: '',
        validade_produto: '',
        observacao: '',
        status: 'REALIZADO',
      });
    }
  }, [initialData, isOpen, actionId]);

  // Set selected objects when list or formData changes
  React.useEffect(() => {
    if (formData.animal_id && animals.length > 0) {
      const animal = animals.find((a) => a.id === formData.animal_id);
      if (animal) {
        // eslint-disable-next-line react-hooks/set-state-in-effect
        setAnimalSelected(animal);
        setAnimalSearchQuery(animal.brinco);
      }
    } else {
      setAnimalSelected(null);
      setAnimalSearchQuery('');
    }

    if (formData.lote_id && lots.length > 0) {
      const lote = lots.find((l) => l.id === formData.lote_id);
      if (lote) {
        setLoteSelected(lote);
        setLoteSearchQuery(lote.nome);
      }
    } else {
      setLoteSelected(null);
      setLoteSearchQuery('');
    }
  }, [animals, lots, formData.animal_id, formData.lote_id]);

  // Alvo coletivo: nº de animais e peso vivo total (animal escolhido ou lote). O carrinho usa
  // isso para mostrar "dose por animal × N = total", custo total e saldo do depósito.
  const [targetInfo, setTargetInfo] = useState<ConsumptionTarget | null>(null);
  // BOV-B-14: a dose por kg usa o peso_atual; avisa quando a última pesagem do alvo está velha.
  const [pesoDefasado, setPesoDefasado] = useState<{ qtd: number; diasMax: number } | null>(null);
  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    if (formData.animal_id) {
      const a = animals.find((x) => x.id === formData.animal_id);
      const peso = Number(a?.peso_atual) || 0;
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setPesoDefasado(diasDefasagemPesagem([a?.data_ultima_pesagem]));
      setTargetInfo({
        count: 1,
        totalWeightKg: peso,
        semPeso: peso > 0 ? 0 : 1,
        label: a ? `#${a.brinco}` : undefined,
      });
      return;
    }
    if (!formData.lote_id) {
      setTargetInfo(null);
      setPesoDefasado(null);
      return;
    }
    let cancelado = false;
    (async () => {
      const datas: unknown[] = [];
      let count = 0;
      let peso = 0;
      let semPeso = 0;
      // Mesmo conjunto que o servidor usa (ATIVO/QUARENTENA, não excluído), em blocos de 1000.
      for (let from = 0; from < 20000; from += 1000) {
        // eslint-disable-next-line no-await-in-loop
        const { data, error } = await supabase
          .from('animais')
          .select('id, peso_atual, data_ultima_pesagem')
          .eq('tenant_id', activeTenantId)
          .eq('lote_id', formData.lote_id)
          .in('status', ['ATIVO', 'QUARENTENA'])
          .is('deleted_at', null)
          .order('id')
          .range(from, from + 999);
        if (error || !data) {
          break;
        }
        data.forEach((r: any) => {
          count += 1;
          datas.push(r.data_ultima_pesagem);
          const w = Number(r.peso_atual) || 0;
          peso += w;
          if (w <= 0) {
            semPeso += 1;
          }
        });
        if (data.length < 1000) {
          break;
        }
      }
      if (!cancelado) {
        setPesoDefasado(diasDefasagemPesagem(datas));
        setTargetInfo({ count, totalWeightKg: peso, semPeso, label: loteSelected?.nome });
      }
    })();
    return () => {
      cancelado = true;
    };
  }, [isOpen, activeTenantId, formData.animal_id, formData.lote_id, animals, loteSelected?.nome]);

  // O carrinho (ConsumptionCart) adiciona sozinho uma linha VAZIA quando não há itens.
  // Só conta como fármaco aplicado a linha com produto do estoque escolhido; senão o
  // simples ato de abrir a etapa 2 burlava a validação (gravava manejo sem fármaco)
  // e ainda zerava a carência digitada.
  const itensValidos = React.useMemo(
    () => produtosAplicados.filter((p) => !!p.produto_id),
    [produtosAplicados]
  );
  const { data: prestadores = [] } = useQuery({
    queryKey: ['prestadores_sanidade', activeTenantId],
    enabled: !!activeTenantId && isOpen,
    staleTime: 60_000,
    queryFn: async () => {
      const { data } = await lerTudo<any>(
        supabase
          .from('parceiros')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .eq('status', 'ATIVO')
          .order('nome')
          .order('id')
      );
      return (data as Array<{ id: string; nome: string }>) ?? [];
    },
  });
  const exigeVet = useExigeVeterinario([
    ...itensValidos.map((p) => p.produto_id),
    formData.produto_id,
  ]);
  const tinhaItensValidos = React.useRef(false);

  // Synchronize carencia_dias when multi-product list changes
  React.useEffect(() => {
    if (itensValidos.length > 0) {
      tinhaItensValidos.current = true;
      const maxCarenciaAbate = Math.max(
        ...itensValidos.map((p) => parseInt(p.carencia_abate_dias) || 0)
      );
      const maxCarenciaLeite = Math.max(
        ...itensValidos.map((p) => parseInt(p.carencia_leite_dias) || 0)
      );
      setFormData((prev) => ({
        ...prev,
        carencia_abate_dias: maxCarenciaAbate > 0 ? String(maxCarenciaAbate) : '',
        carencia_leite_dias: maxCarenciaLeite > 0 ? String(maxCarenciaLeite) : '',
      }));
    } else if (tinhaItensValidos.current) {
      // Só limpa quando os fármacos foram removidos; a linha vazia não apaga o que o usuário digitou.
      tinhaItensValidos.current = false;
      setFormData((prev) => ({ ...prev, carencia_abate_dias: '', carencia_leite_dias: '' }));
    }
  }, [itensValidos]);
  // SAN-01: manejo agendado para vários animais guarda quem foi escolhido; confirmar aplica exatamente neles.
  const qtdSelecao =
    initialData?.status === 'PENDENTE' && Array.isArray(initialData?.alvo_animais)
      ? initialData.alvo_animais.length
      : 0;
  const { data: brincosSelecao = [] } = useQuery({
    queryKey: ['sanidade_selecao_brincos', initialData?.id],
    enabled: isOpen && qtdSelecao > 0,
    queryFn: async () =>
      (
        await lerPorIds<any>(initialData.alvo_animais as string[], (bloco) =>
          supabase.from('animais').select('id, brinco').in('id', bloco).order('id')
        )
      ).map((a) => String(a.brinco ?? '—')),
  });

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    const isAplicacaoDone =
      initialData || ehProcedimento(formData.tipo) ? !!formData.produto : itensValidos.length > 0;

    if (!isAplicacaoDone) {
      showValidationAlert(
        '⚠️  Por favor, adicione ao menos um fármaco ou insumo na etapa de Aplicação.'
      );
      setActiveEtapa('aplicacao');
      return;
    }

    // Confirmar um manejo agendado (ou editar o produto de um pendente) com produto do estoque e sem
    // dose: o servidor assumiria 1 unidade por animal. Peça a dose antes (SAN-02).
    if (
      initialData &&
      formData.status === 'REALIZADO' &&
      formData.produto_id &&
      erroDaDose(formData.dose)
    ) {
      showValidationAlert(`⚠️ "${formData.produto}": ${erroDaDose(formData.dose)}`);
      setActiveEtapa('aplicacao');
      return;
    }

    // Sem quantidade a dose ficaria vazia e o servidor assumiria 1 unidade do estoque.
    if (!initialData) {
      const semDose = itensValidos.find(
        (p) => !(Number(p.quantidade) > 0) && !String(p.dose || '').trim()
      );
      if (semDose) {
        showValidationAlert(
          `⚠️ Informe a dose/quantidade aplicada de "${semDose.nome || semDose.produto}".`
        );
        setActiveEtapa('aplicacao');
        return;
      }
    }

    if (!formData.animal_id && !formData.lote_id && qtdSelecao === 0) {
      showValidationAlert('⚠️ Selecione o animal ou lote alvo no Contexto.');
      setActiveEtapa('contexto');
      return;
    }
    if (!initialData && caso.modo === 'novo' && !caso.doencaId) {
      showValidationAlert('⚠️ Escolha a doença do caso clínico (ou desmarque o caso).');
      setActiveEtapa('contexto');
      return;
    }
    if (!initialData && caso.modo === 'continuar' && !caso.casoId) {
      showValidationAlert('⚠️ Escolha o caso clínico que está sendo tratado.');
      setActiveEtapa('contexto');
      return;
    }

    const todayDate = new Date();
    todayDate.setHours(0, 0, 0, 0);
    const manejoDate = new Date(`${formData.data_manejo}T00:00:00`);
    if (formData.status === 'REALIZADO' && manejoDate > todayDate) {
      toast.error('⚠️ Data futura não permitida para status REALIZADO.');
      setActiveEtapa('contexto');
      return;
    }

    if (
      formData.status === 'REALIZADO' &&
      formData.validade_produto &&
      formData.validade_produto < formData.data_manejo
    ) {
      toast.error('⚠️ Frasco vencido: a validade é anterior à data do manejo.');
      setActiveEtapa('contexto');
      return;
    }

    // Tipo padrão "Vacina" esquecido: antibiótico/antiparasitário lançado como vacina distorce
    // cobertura vacinal e custo por tipo. Pede a troca antes de gravar.
    if (formData.tipo === 'vacina') {
      const naoVacina = produtosAplicados.find((p) =>
        /oxitetraciclina|penicilina|ivermectina|doramectina|abamectina|florfenicol|enrofloxacin|tilmicosina|ceftiofur|antibi[oó]tic|antiparasit|vermifug/i.test(
          String(p.nome || '')
        )
      );
      if (naoVacina) {
        showValidationAlert(
          `⚠️ "${naoVacina.nome}" não é vacina. Troque o Tipo de Manejo (Medicamento ou Vermífugo) antes de gravar.`
        );
        setActiveEtapa('contexto');
        return;
      }
    }

    // BOV-B-13: animais do alvo fora da faixa de aplicação do produto (sexo, idade, prenhez).
    let observacoesExtra = '';
    if (!initialData) {
      const idsProdutos = [
        ...new Set(itensValidos.map((p: any) => p.produto_id).filter(Boolean)),
      ] as string[];
      if (idsProdutos.length > 0 && (formData.animal_id || formData.lote_id)) {
        const { data: exc } = await supabase.rpc('sanidade_excecoes_faixa', {
          p_produto_ids: idsProdutos,
          p_animal_id: formData.animal_id || null,
          p_lote_id: formData.animal_id ? null : formData.lote_id || null,
        });
        const e = exc as {
          total?: number;
          itens?: { produto: string; brinco: string; motivo: string }[];
        } | null;
        if (e && Number(e.total) > 0) {
          const linhas = (e.itens || [])
            .slice(0, 8)
            .map((x) => `• ${x.produto} em #${x.brinco}: ${x.motivo}`)
            .join('\n');
          const ok = await confirm({
            title: concordar(`${e.total} animal(is) fora da faixa de aplicação`),
            description: `${linhas}${Number(e.total) > 8 ? `\n… e mais ${Number(e.total) - 8}.` : ''}\n\nAplicar assim mesmo?`,
            confirmText: 'Aplicar assim mesmo',
            cancelText: 'Voltar e revisar',
            variant: 'danger',
          });
          if (!ok) {
            return;
          }
          observacoesExtra = concordar(
            `Aplicação confirmada fora da faixa do produto (${e.total} animal(is)).`
          );
        }
      }
    }

    setLoading(true);
    try {
      const payload = {
        ...formData,
        ...(observacoesExtra
          ? {
              observacao: [formData.observacao, observacoesExtra].filter(Boolean).join(' | '),
            }
          : {}),
        // Cirurgia também envia os insumos do carrinho (anestésico, sutura…): antes eram
        // descartados e o estoque/custo do procedimento nunca era lançado.
        produtos: initialData ? [] : itensValidos,
        calendario_item_id: calItemId || undefined,
        caso_id: caso.modo === 'continuar' && formData.animal_id ? caso.casoId : undefined,
        caso_novo_doenca_id: caso.modo === 'novo' && formData.animal_id ? caso.doencaId : undefined,
        caso_novo_gravidade: caso.gravidade,
        caso_novo_descricao: caso.descricao,
        // Para o custo total (dose por animal × nº de animais) calculado na tela.
        ...(!initialData && Number(formData.custo_servico) > 0
          ? { vencimento_servico: vencimentoNovo ?? formData.data_manejo }
          : {}),
        alvo_animais: targetInfo?.count ?? 1,
        alvo_peso_kg: targetInfo?.totalWeightKg ?? 0,
      };
      await onSubmit(payload);
      clearDraft();
    } catch {
      // o erro já foi mostrado por quem grava: o formulário fica aberto com tudo preenchido
    } finally {
      setLoading(false);
    }
  };

  const reforcoVale = criaReforco(formData.tipo, formData.status, initialData?.status);

  // --- HEALTH ENGINE ---
  const healthStats = useMemo(() => {
    let bloqueioAbate = null;
    let bloqueioAbateAte: string | null = null;
    let bloqueioLeite = null;
    let dataReforco = null;

    // Datas em calendário LOCAL (new Date('AAAA-MM-DD') é UTC e mostrava 1 dia antes).
    // Regra do romaneio no banco: bloqueado até manejo + carência (inclusive); o
    // primeiro dia liberado é o seguinte.
    if (formData.data_manejo && parseLocalDate(formData.data_manejo)) {
      // Regra 1: Carência Abate
      const carenciaAbate = parseInt(formData.carencia_abate_dias);
      const libAbate = calcLiberacaoCarencia(formData.data_manejo, carenciaAbate);
      if (libAbate) {
        bloqueioAbate = libAbate.dataLiberacao.toLocaleDateString('pt-BR');
        // Último dia bloqueado = manejo + carência (inclusive): é o que o servidor
        // (romaneio e dashboard) compara; o dia seguinte é o 1º liberado.
        const ultimoBloqueado = new Date(libAbate.dataLiberacao);
        ultimoBloqueado.setDate(ultimoBloqueado.getDate() - 1);
        bloqueioAbateAte = ultimoBloqueado.toLocaleDateString('pt-BR');
      }

      // Regra 1.1: Carência Leite (último dia de descarte = manejo + carência)
      const carenciaLeite = parseInt(formData.carencia_leite_dias);
      const libLeite = calcLiberacaoCarencia(formData.data_manejo, carenciaLeite);
      if (libLeite) {
        const ultimoDia = new Date(libLeite.dataLiberacao);
        ultimoDia.setDate(ultimoDia.getDate() - 1);
        bloqueioLeite = ultimoDia.toLocaleDateString('pt-BR');
      }

      // Regra 2: Reforço Vacinal
      const reforco = parseInt(formData.reforco_dias);
      if (reforco > 0 && reforcoVale) {
        const iso = addDaysISO(formData.data_manejo, reforco);
        const dReforco = parseLocalDate(iso);
        if (dReforco) {
          dataReforco = dReforco.toLocaleDateString('pt-BR');
        }
      }
    }
    return { bloqueioAbate, bloqueioAbateAte, bloqueioLeite, dataReforco };
  }, [
    formData.data_manejo,
    formData.carencia_abate_dias,
    formData.carencia_leite_dias,
    formData.reforco_dias,
    reforcoVale,
  ]);

  const limitingProductInfo = useMemo(() => {
    if (produtosAplicados.length === 0) {
      return null;
    }
    let maxAbate = -1;
    let maxLeite = -1;
    let limitProductAbate = null;
    let limitProductLeite = null;
    for (const p of produtosAplicados) {
      const pCarenciaAbate = parseInt(p.carencia_abate_dias) || 0;
      if (pCarenciaAbate > maxAbate) {
        maxAbate = pCarenciaAbate;
        limitProductAbate = p;
      }
      const pCarenciaLeite = parseInt(p.carencia_leite_dias) || 0;
      if (pCarenciaLeite > maxLeite) {
        maxLeite = pCarenciaLeite;
        limitProductLeite = p;
      }
    }
    return {
      abate:
        maxAbate > 0
          ? { dias: maxAbate, nome: limitProductAbate?.produto || limitProductAbate?.nome }
          : null,
      leite:
        maxLeite > 0
          ? { dias: maxLeite, nome: limitProductLeite?.produto || limitProductLeite?.nome }
          : null,
    };
  }, [produtosAplicados]);

  const handleAnimalChange = (animal: any) => {
    setFormData((prev) => ({ ...prev, animal_id: animal.id, lote_id: '' }));
    setAnimalSelected(animal);
    setLoteSelected(null);
    setLoteSearchQuery('');
  };

  const clearAnimal = () => {
    setFormData((prev) => ({ ...prev, animal_id: '' }));
    setAnimalSelected(null);
    setAnimalSearchQuery('');
  };

  const handleLoteChange = (lote: any) => {
    setFormData((prev) => ({ ...prev, lote_id: lote.id, animal_id: '' }));
    setLoteSelected(lote);
    setAnimalSelected(null);
    setAnimalSearchQuery('');
  };

  const clearLote = () => {
    setFormData((prev) => ({ ...prev, lote_id: '' }));
    setLoteSelected(null);
    setLoteSearchQuery('');
  };

  const filteredAnimals = animals
    .filter((a) => a.brinco?.toLowerCase().includes(animalSearchQuery.toLowerCase()))
    .slice(0, 100);

  const filteredLots = lots.filter((l) =>
    l.nome?.toLowerCase().includes(loteSearchQuery.toLowerCase())
  );

  const ETAPAS_CONFIG = [
    { id: 'contexto', label: '1. Contexto & Alvos', icon: UserCheck, color: '#3b82f6' },
    { id: 'aplicacao', label: '2. Fármacos / Procedimento', icon: FlaskConical, color: '#f59e0b' },
    { id: 'regras', label: '3. Carência & Alertas', icon: AlertCircle, color: '#10b981' },
  ];

  const isContextoDone =
    !!formData.titulo.trim() && (!!formData.animal_id || !!formData.lote_id || qtdSelecao > 0);
  const isAplicacaoDone =
    initialData || ehProcedimento(formData.tipo) ? !!formData.produto : itensValidos.length > 0;
  const isRegrasDone = !!formData.status;

  const blocoServico = (
    <>
      <div className="tauze-field-group">
        <label className="tauze-label">Custo do serviço (R$, opcional)</label>
        <CampoMoeda
          className="tauze-input"
          min="0"
          placeholder="Honorário, exame de laboratório..."
          value={formData.custo_servico ?? ''}
          onChange={(e) => setFormData({ ...formData, custo_servico: e.target.value })}
        />
      </div>

      {!initialData && Number(formData.custo_servico) > 0 && (
        <div className="tauze-field-group">
          <label className="tauze-label">Vencimento da conta a pagar</label>
          <input
            className="tauze-input"
            type="date"
            value={vencimentoNovo ?? formData.data_manejo ?? ''}
            onChange={(e) => setVencimentoNovo(e.target.value)}
          />
          <span style={{ fontSize: '11px', opacity: 0.7 }}>
            A conta é gerada ao salvar. Apague a data para não lançar no financeiro.
          </span>
        </div>
      )}

      {initialData?.id && Number(formData.custo_servico) > 0 && (
        <div className="tauze-field-group">
          {temConta ? (
            <>
              <span style={{ fontSize: '12px', color: '#10b981', fontWeight: 700 }}>
                ✅ Conta a pagar já gerada para este serviço
              </span>
              <button
                type="button"
                className="glass-btn secondary"
                disabled={gerandoCp}
                onClick={desfazerContaPagar}
              >
                {gerandoCp ? 'Desfazendo...' : 'Desfazer conta a pagar'}
              </button>
            </>
          ) : (
            <>
              <label className="tauze-label">Gerar conta a pagar — vencimento</label>
              <input
                className="tauze-input"
                type="date"
                value={vencimentoCp}
                onChange={(e) => setVencimentoCp(e.target.value)}
              />
              <button
                type="button"
                className="glass-btn secondary"
                disabled={gerandoCp || !vencimentoCp}
                onClick={gerarContaPagar}
              >
                {gerandoCp ? 'Gerando...' : 'Gerar conta a pagar'}
              </button>
            </>
          )}
        </div>
      )}

      <div className="tauze-field-group">
        <label className="tauze-label">Prestador do serviço (opcional)</label>
        <SearchableSelect
          value={formData.prestador_id ?? ''}
          onChange={(v: string) => setFormData({ ...formData, prestador_id: v })}
          options={[
            { value: '', label: 'Nenhum' },
            ...prestadores.map((p) => ({ value: p.id, label: p.nome })),
          ]}
          placeholder="Veterinário, laboratório..."
        />
      </div>
    </>
  );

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
      title={initialData ? 'Editar Registro Sanitário' : 'Novo Registro Sanitário'}
      subtitle={
        initialData
          ? `Editando: ${initialData.titulo || initialData.tipo || 'Registro'} — ${initialData.data_manejo ? new Date(`${initialData.data_manejo}T00:00:00`).toLocaleDateString('pt-BR') : ''}`
          : 'Registre vacinas, medicamentos ou tratamentos.'
      }
      icon={HeartPulse}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Registro'}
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
          {ETAPAS_CONFIG.map((et) => {
            let isCompleted = false;
            if (et.id === 'contexto') {
              isCompleted = isContextoDone;
            }
            if (et.id === 'aplicacao') {
              isCompleted = isAplicacaoDone;
            }
            if (et.id === 'regras') {
              isCompleted = isRegrasDone;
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
                  {isCompleted ? <UserCheck size={16} /> : <Icon size={16} />}
                </div>
                <span style={{ fontSize: '13px', flex: 1 }}>{et.label}</span>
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
              {ETAPAS_CONFIG.find((e) => e.id === activeEtapa)?.label}
            </h3>
            <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
              {activeEtapa === 'contexto' && 'Defina os dados da operação e os animais/lotes alvo.'}
              {activeEtapa === 'aplicacao' &&
                'Especifique os medicamentos, dosagens e via de aplicação.'}
              {activeEtapa === 'regras' &&
                'Configure a carência de abate, retorno ao leite e revacinação.'}
            </p>
          </div>

          {activeEtapa === 'contexto' && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <FileText size={14} /> Título / Descrição
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Ex: Vacinação contra Aftosa"
                  value={formData.titulo}
                  onChange={(e) => setFormData({ ...formData, titulo: e.target.value })}
                  required
                />
              </div>

              {!initialData && (
                <ItemCalendarioCampo
                  value={calItemId}
                  onChange={(id, item) => {
                    setCalItemId(id);
                    if (item) {
                      setFormData((prev: any) => ({
                        ...prev,
                        titulo: prev.titulo?.trim() ? prev.titulo : item.nome,
                        tipo:
                          item.tipo && tiposDoForm.some((t) => t.value === item.tipo)
                            ? item.tipo
                            : prev.tipo,
                      }));
                    }
                  }}
                />
              )}

              <div className="tauze-input-grid grid-col-3">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Stethoscope size={14} /> Tipo de Manejo
                  </label>
                  <SearchableSelect
                    value={formData.tipo}
                    onChange={(val: any) => setFormData({ ...formData, tipo: val })}
                    options={tiposDoForm.map((t) => ({ value: t.value, label: t.label }))}
                  />
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Clock size={14} /> Data do Manejo
                  </label>
                  <input
                    className="tauze-input"
                    type="date"
                    value={formData.data_manejo}
                    onChange={(e) => setFormData({ ...formData, data_manejo: e.target.value })}
                    required
                  />
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Activity size={14} /> Status
                  </label>
                  <SearchableSelect
                    value={formData.status}
                    onChange={(val: any) => setFormData({ ...formData, status: val })}
                    options={[
                      { value: `REALIZADO`, label: `Realizado` },
                      { value: `PENDENTE`, label: `Pendente` },
                    ]}
                  />
                </div>
              </div>

              {!initialData && formData.tipo === 'medicamento' && formData.animal_id && (
                <CasoClinicoBloco animalId={formData.animal_id} value={caso} onChange={setCaso} />
              )}

              {qtdSelecao > 0 && !formData.animal_id && !formData.lote_id && (
                <div
                  role="status"
                  style={{
                    padding: '10px 14px',
                    borderRadius: '10px',
                    border: '1px solid hsl(var(--border))',
                    fontSize: '13px',
                    lineHeight: 1.5,
                  }}
                >
                  <strong>
                    {qtdSelecao} {qtdSelecao === 1 ? 'animal escolhido' : 'animais escolhidos'} no
                    agendamento
                  </strong>
                  {brincosSelecao.length > 0 && (
                    <>
                      : {brincosSelecao.slice(0, 12).join(', ')}
                      {brincosSelecao.length > 12 ? '…' : ''}
                    </>
                  )}
                  . Ao marcar como Realizado, a aplicação vale só para eles. Para mudar, escolha um
                  animal ou um lote abaixo.
                </div>
              )}

              <div className="tauze-input-grid grid-col-2">
                {/* Animal Selection Autocomplete */}
                <div className="tauze-field-group" style={{ position: 'relative' }}>
                  <label
                    className="tauze-label"
                    style={{ display: 'flex', alignItems: 'center', gap: '6px' }}
                  >
                    <Search size={14} /> Animal (Foco Individual)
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
                          style={{
                            fontWeight: 800,
                            fontSize: '13px',
                            color: 'hsl(var(--text-main))',
                          }}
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
                        disabled={travadoRealizado}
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
                        title={travadoRealizado ? AVISO_TRAVADO : 'Remover animal'}
                      >
                        <X size={14} />
                      </button>
                    </div>
                  ) : (
                    /* SEARCH INPUT */
                    <div
                      className="autocomplete-wrapper"
                      style={{ position: 'relative', width: '100%' }}
                      ref={animalSearchRef}
                    >
                      <div
                        className="search-input-container"
                        style={{ position: 'relative', width: '100%' }}
                      >
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder={
                            formData.lote_id
                              ? 'Bloqueado (Lote selecionado)'
                              : 'Digite para filtrar pelo brinco...'
                          }
                          value={animalSearchQuery}
                          onChange={(e) => {
                            setAnimalSearchQuery(e.target.value);
                            setShowAnimalDropdown(true);
                          }}
                          onFocus={() => !formData.lote_id && setShowAnimalDropdown(true)}
                          disabled={!!formData.lote_id}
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

                      {showAnimalDropdown && !formData.lote_id && (
                        <div
                          className="autocomplete-dropdown animate-fade-in"
                          style={{
                            position: 'absolute',
                            top: 'calc(100% + 4px)',
                            left: 0,
                            width: '100%',
                            maxHeight: '220px',
                            overflowY: 'auto',
                            background: 'hsl(var(--bg-card))',
                            border: '1px solid hsl(var(--border))',
                            borderRadius: '14px',
                            zIndex: 999,
                            boxShadow: '0 12px 40px rgba(0,0,0,0.25)',
                            display: 'flex',
                            flexDirection: 'column',
                          }}
                        >
                          {filteredAnimals.length === 0 ? (
                            <div
                              style={{
                                padding: '16px',
                                color: 'hsl(var(--text-muted))',
                                fontSize: '13px',
                                fontWeight: 600,
                                textAlign: 'center',
                              }}
                            >
                              Nenhum animal ativo encontrado
                            </div>
                          ) : (
                            filteredAnimals.map((a: any, idx: number) => (
                              <div
                                key={a.id}
                                onClick={() => {
                                  setAnimalSearchQuery(a.brinco);
                                  handleAnimalChange(a);
                                  setShowAnimalDropdown(false);
                                }}
                                style={{
                                  padding: '12px 16px',
                                  cursor: 'pointer',
                                  display: 'flex',
                                  alignItems: 'center',
                                  justifyContent: 'space-between',
                                  borderBottom:
                                    idx < filteredAnimals.length - 1
                                      ? '1px solid hsl(var(--border) / 0.5)'
                                      : 'none',
                                  transition: 'background 0.15s',
                                }}
                                className="autocomplete-option"
                              >
                                <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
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
                                              a.sexo === 'M' || a.sexo === 'MACHO' || a.sexo === 'm'
                                                ? 'hsl(217 91% 60% / 0.12)'
                                                : 'hsl(316 73% 69% / 0.12)',
                                            color:
                                              a.sexo === 'M' || a.sexo === 'MACHO' || a.sexo === 'm'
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
                              </div>
                            ))
                          )}
                        </div>
                      )}
                    </div>
                  )}
                </div>

                {/* Lote Selection Autocomplete */}
                <div className="tauze-field-group" style={{ position: 'relative' }}>
                  <label
                    className="tauze-label"
                    style={{ display: 'flex', alignItems: 'center', gap: '6px' }}
                  >
                    <Layers size={14} /> Lote (Foco Coletivo)
                  </label>

                  {loteSelected ? (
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
                        {loteSelected.nome?.slice(0, 2).toUpperCase()}
                      </div>
                      <div style={{ flex: 1, minWidth: 0 }}>
                        <div
                          style={{
                            fontWeight: 800,
                            fontSize: '13px',
                            color: 'hsl(var(--text-main))',
                          }}
                        >
                          {loteSelected.nome}
                        </div>
                        <div
                          style={{
                            fontSize: '10px',
                            color: 'hsl(var(--text-muted))',
                            fontWeight: 600,
                          }}
                        >
                          Lote Ativo
                        </div>
                      </div>
                      <button
                        type="button"
                        onClick={clearLote}
                        disabled={travadoRealizado}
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
                        title={travadoRealizado ? AVISO_TRAVADO : 'Remover lote'}
                      >
                        <X size={14} />
                      </button>
                    </div>
                  ) : (
                    /* SEARCH INPUT */
                    <div
                      className="autocomplete-wrapper"
                      style={{ position: 'relative', width: '100%' }}
                      ref={loteSearchRef}
                    >
                      <div
                        className="search-input-container"
                        style={{ position: 'relative', width: '100%' }}
                      >
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder={
                            formData.animal_id
                              ? 'Bloqueado (Animal selecionado)'
                              : 'Digite para filtrar pelo lote...'
                          }
                          value={loteSearchQuery}
                          onChange={(e) => {
                            setLoteSearchQuery(e.target.value);
                            setShowLoteDropdown(true);
                          }}
                          onFocus={() => !formData.animal_id && setShowLoteDropdown(true)}
                          disabled={!!formData.animal_id}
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

                      {showLoteDropdown && !formData.animal_id && (
                        <div
                          className="autocomplete-dropdown animate-fade-in"
                          style={{
                            position: 'absolute',
                            top: 'calc(100% + 4px)',
                            left: 0,
                            width: '100%',
                            maxHeight: '220px',
                            overflowY: 'auto',
                            background: 'hsl(var(--bg-card))',
                            border: '1px solid hsl(var(--border))',
                            borderRadius: '14px',
                            zIndex: 999,
                            boxShadow: '0 12px 40px rgba(0,0,0,0.25)',
                            display: 'flex',
                            flexDirection: 'column',
                          }}
                        >
                          {filteredLots.length === 0 ? (
                            <div
                              style={{
                                padding: '16px',
                                color: 'hsl(var(--text-muted))',
                                fontSize: '13px',
                                fontWeight: 600,
                                textAlign: 'center',
                              }}
                            >
                              Nenhum lote ativo encontrado
                            </div>
                          ) : (
                            filteredLots.map((l: any, idx: number) => (
                              <div
                                key={l.id}
                                onClick={() => {
                                  setLoteSearchQuery(l.nome);
                                  handleLoteChange(l);
                                  setShowLoteDropdown(false);
                                }}
                                style={{
                                  padding: '12px 16px',
                                  cursor: 'pointer',
                                  display: 'flex',
                                  alignItems: 'center',
                                  justifyContent: 'space-between',
                                  borderBottom:
                                    idx < filteredLots.length - 1
                                      ? '1px solid hsl(var(--border) / 0.5)'
                                      : 'none',
                                  transition: 'background 0.15s',
                                }}
                                className="autocomplete-option"
                              >
                                <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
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
                                    #{l.nome?.slice(0, 2).toUpperCase()}
                                  </div>
                                  <div>
                                    <div
                                      style={{
                                        fontWeight: 800,
                                        fontSize: '13px',
                                        color: 'hsl(var(--text-main))',
                                      }}
                                    >
                                      {l.nome}
                                    </div>
                                    <div
                                      style={{
                                        fontSize: '11px',
                                        color: 'hsl(var(--text-muted))',
                                        marginTop: '2px',
                                      }}
                                    >
                                      Status: {l.status}
                                    </div>
                                  </div>
                                </div>
                              </div>
                            ))
                          )}
                        </div>
                      )}
                    </div>
                  )}
                </div>
              </div>
            </div>
          )}

          {activeEtapa === 'aplicacao' && (
            <div className="animate-slide-up">
              {ehProcedimento(formData.tipo) ? (
                /* ── CIRURGIA: campos do procedimento + carrinho de insumos cirúrgicos ── */
                <div style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}>
                  {/* Descrição e responsável */}
                  <div className="tauze-input-grid grid-col-3">
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <FlaskConical size={14} /> Descrição do Procedimento
                      </label>
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder={
                          formData.tipo === 'casco'
                            ? 'Ex: Casqueamento e ferradura nova'
                            : formData.tipo === 'dentes'
                              ? 'Ex: Grosagem dos dentes'
                              : 'Ex: Castração Inguinal'
                        }
                        value={formData.produto}
                        onChange={(e) => setFormData({ ...formData, produto: e.target.value })}
                      />
                    </div>

                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <UserCheck size={14} /> Veterinário Responsável
                        {exigeVet && <span style={{ color: '#dc2626' }}> *</span>}
                      </label>
                      <CampoTecnico
                        value={formData.veterinario}
                        onChange={(veterinario) => setFormData({ ...formData, veterinario })}
                      />
                    </div>

                    {blocoServico}

                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <UserCheck size={14} /> Auxiliar / Aplicador
                      </label>
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder="Ex: Técnico de campo"
                        value={formData.aplicador}
                        onChange={(e) => setFormData({ ...formData, aplicador: e.target.value })}
                      />
                    </div>
                  </div>

                  {/* Carrinho de insumos do procedimento */}
                  <ConsumptionCart
                    items={produtosAplicados}
                    onChange={setProdutosAplicados}
                    title="Insumos do Procedimento"
                    subtitle="Anestésicos, material de sutura, antissépticos e outros insumos consumidos no procedimento."
                    showHealthFields={true}
                    filterModule="bovinocultura_sanidade"
                  />
                </div>
              ) : initialData ? (
                /* ── EDIÇÃOO de registro existente (produto único legado) ── */
                <div className="tauze-input-grid grid-col-2">
                  <div
                    className="tauze-field-group"
                    style={{ gridColumn: 'span 1' }}
                    ref={productSearchRef}
                  >
                    <label className="tauze-label">
                      <FlaskConical size={14} /> Fármaco / Insumo (Estoque)
                    </label>
                    <div style={{ position: 'relative' }}>
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder="Buscar no estoque..."
                        value={formData.produto}
                        disabled={travadoRealizado}
                        title={travadoRealizado ? AVISO_TRAVADO : undefined}
                        onChange={(e) => {
                          setFormData({ ...formData, produto: e.target.value, produto_id: '' });
                          setShowProductDropdown(true);
                        }}
                        onFocus={() => !travadoRealizado && setShowProductDropdown(true)}
                        style={{
                          borderColor:
                            formData.produto && !formData.produto_id ? '#f59e0b' : undefined,
                        }}
                      />
                      {formData.produto_id && (
                        <div
                          style={{
                            position: 'absolute',
                            right: '8px',
                            top: '50%',
                            transform: 'translateY(-50%)',
                            background: '#10b981',
                            color: '#fff',
                            borderRadius: '6px',
                            padding: '2px 8px',
                            fontSize: '10px',
                            fontWeight: 800,
                          }}
                        >
                          {`R$${decimal(availableProducts.find((p) => p.id === formData.produto_id)?.custo_medio || 0)}/un`}
                        </div>
                      )}
                      {showProductDropdown && !travadoRealizado && (
                        <div
                          className="autocomplete-dropdown animate-fade-in"
                          style={{
                            position: 'absolute',
                            top: 'calc(100% + 4px)',
                            left: 0,
                            width: '100%',
                            maxHeight: '200px',
                            overflowY: 'auto',
                            background: 'hsl(var(--bg-card))',
                            border: '1px solid hsl(var(--border))',
                            borderRadius: '14px',
                            zIndex: 999,
                            boxShadow: '0 12px 40px rgba(0,0,0,0.25)',
                            display: 'flex',
                            flexDirection: 'column',
                          }}
                        >
                          {availableProducts.filter((p) =>
                            p.nome?.toLowerCase().includes((formData.produto || '').toLowerCase())
                          ).length === 0 ? (
                            <div
                              style={{
                                padding: '12px',
                                color: '#f87171',
                                fontSize: '12.5px',
                                textAlign: 'center',
                                fontWeight: 700,
                              }}
                            >
                              ⚠️ Produto não encontrado no estoque. Cadastre-o em Insumos.
                            </div>
                          ) : (
                            availableProducts
                              .filter((p) =>
                                p.nome
                                  ?.toLowerCase()
                                  .includes((formData.produto || '').toLowerCase())
                              )
                              .map((p: any) => (
                                <div
                                  key={p.id}
                                  onClick={() => {
                                    setFormData((prev) => ({
                                      ...prev,
                                      produto: p.nome,
                                      produto_id: p.id,
                                    }));
                                    setShowProductDropdown(false);
                                  }}
                                  className="autocomplete-option"
                                  style={{
                                    padding: '10px 16px',
                                    cursor: 'pointer',
                                    borderBottom: '1px solid hsl(var(--border) / 0.5)',
                                    transition: 'background 0.15s',
                                    display: 'flex',
                                    justifyContent: 'space-between',
                                    alignItems: 'center',
                                  }}
                                >
                                  <div>
                                    <div
                                      style={{
                                        fontWeight: 800,
                                        fontSize: '13px',
                                        color: 'hsl(var(--text-main))',
                                      }}
                                    >
                                      {p.nome}
                                    </div>
                                    {p.marca && (
                                      <div
                                        style={{
                                          fontSize: '10px',
                                          color: 'hsl(var(--text-muted))',
                                          marginTop: '2px',
                                          fontWeight: 600,
                                        }}
                                      >
                                        Marca: {p.marca}
                                      </div>
                                    )}
                                  </div>
                                  <div
                                    style={{
                                      textAlign: 'right',
                                      fontSize: '11px',
                                      fontWeight: 700,
                                      color: '#10b981',
                                      flexShrink: 0,
                                      marginLeft: '8px',
                                    }}
                                  >
                                    {`R$${decimal(p.custo_medio || 0, 2)}/un`}
                                  </div>
                                </div>
                              ))
                          )}
                        </div>
                      )}
                    </div>
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Hash size={14} /> Dose / Quantidade
                    </label>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Ex: 2ml"
                      value={formData.dose}
                      disabled={travadoRealizado}
                      title={travadoRealizado ? AVISO_TRAVADO : undefined}
                      onChange={(e) => setFormData({ ...formData, dose: e.target.value })}
                    />
                  </div>

                  {travadoRealizado && (
                    <div
                      style={{
                        gridColumn: '1 / -1',
                        fontSize: '12px',
                        fontWeight: 600,
                        color: 'hsl(var(--text-muted))',
                      }}
                    >
                      {AVISO_TRAVADO}
                    </div>
                  )}

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Activity size={14} /> Via de Aplicação
                    </label>
                    <SearchableSelect
                      value={formData.via_aplicacao}
                      onChange={(val: any) => setFormData({ ...formData, via_aplicacao: val })}
                      options={[
                        { value: `IM`, label: `Intramuscular (IM)` },
                        { value: `SC`, label: `Subcutânea (SC)` },
                        { value: `ORAL`, label: `Oral` },
                        { value: `TOPICO`, label: `Tópico` },
                        { value: `IV`, label: `Intravenosa (IV)` },
                      ]}
                    />
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Hash size={14} /> Local de Aplicação
                    </label>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Ex: Tábua do Pescoço, Garupa..."
                      value={formData.local_aplicacao}
                      onChange={(e) =>
                        setFormData({ ...formData, local_aplicacao: e.target.value })
                      }
                    />
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <UserCheck size={14} /> Veterinário responsável
                      {exigeVet && <span style={{ color: '#dc2626' }}> *</span>}
                    </label>
                    <CampoTecnico
                      value={formData.veterinario}
                      onChange={(veterinario) => setFormData({ ...formData, veterinario })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <UserCheck size={14} /> Aplicador / Responsável
                    </label>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Quem aplicou?"
                      value={formData.aplicador}
                      onChange={(e) => setFormData({ ...formData, aplicador: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Activity size={14} /> Temperatura retal do animal (°C)
                    </label>
                    <CampoNumero
                      className="tauze-input"
                      min="35"
                      max="43"
                      placeholder="Ex: 38,5 (35 a 43)"
                      value={formData.temperatura_aplicacao}
                      onChange={(e) =>
                        setFormData({ ...formData, temperatura_aplicacao: e.target.value })
                      }
                    />
                  </div>
                </div>
              ) : (
                /* ── NOVO REGISTRO: ConsumptionCart multi-produto ── */
                <div style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}>
                  {pesoDefasado && (
                    <div
                      role="status"
                      style={{
                        padding: '10px 14px',
                        borderRadius: '10px',
                        background: 'rgba(245, 158, 11, 0.12)',
                        border: '1px solid rgba(245, 158, 11, 0.4)',
                        fontSize: '13px',
                      }}
                    >
                      ⚠️{' '}
                      {pesoDefasado.qtd === 1
                        ? '1 animal está'
                        : quantos(pesoDefasado.qtd, 'animal está', 'animais estão')}{' '}
                      sem pesagem há mais de {LIMITE_DIAS_PESAGEM} dias (a mais antiga:{' '}
                      {Number.isFinite(pesoDefasado.diasMax)
                        ? quantos(pesoDefasado.diasMax, 'dia', 'dias')
                        : 'nunca pesado'}
                      ). A dose por kg usa o último peso registrado e pode ficar abaixo do real:
                      pese antes ou confira a dose.
                    </div>
                  )}
                  <ConsumptionCart
                    items={produtosAplicados}
                    onChange={setProdutosAplicados}
                    title="Fármacos / Insumos"
                    subtitle="Informe os medicamentos ou vacinas aplicados, com baixa automática de estoque. A dose é POR ANIMAL: o estoque baixa dose × nº de animais do alvo."
                    showHealthFields={true}
                    filterModule="bovinocultura_sanidade"
                    targetAnimals={targetInfo}
                    allowWeightDose
                  />
                </div>
              )}
            </div>
          )}
          {activeEtapa === 'regras' && (
            <div className="animate-slide-up">
              <div className="tauze-input-grid grid-col-3">
                {reforcoVale && (
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <BellRing size={14} /> Reforço Agendado (Dias)
                    </label>
                    <CampoNumero
                      casas={0}
                      className="tauze-input"
                      placeholder="Ex: 21 (Opcional)"
                      value={formData.reforco_dias}
                      onChange={(e) => setFormData({ ...formData, reforco_dias: e.target.value })}
                    />
                  </div>
                )}

                {!ehProcedimento(formData.tipo) && (
                  <>
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <AlertCircle size={14} /> Carência Abate (Dias)
                      </label>
                      <CampoNumero
                        casas={0}
                        className="tauze-input"
                        placeholder="Ex: 30"
                        value={formData.carencia_abate_dias}
                        onChange={(e) =>
                          setFormData({ ...formData, carencia_abate_dias: e.target.value })
                        }
                      />
                      <p className="dica-do-formulario">
                        Vem do cadastro do insumo. O animal fica bloqueado para abate até o fim do
                        prazo.
                      </p>
                      {limitingProductInfo?.abate && (
                        <span
                          style={{
                            fontSize: '11px',
                            color: 'hsl(var(--text-muted))',
                            marginTop: '4px',
                            display: 'block',
                          }}
                        >
                          Maior carência do lote:{' '}
                          <strong style={{ color: 'hsl(var(--brand))' }}>
                            {limitingProductInfo.abate.dias} dias
                          </strong>{' '}
                          (<strong>{limitingProductInfo.abate.nome}</strong>)
                        </span>
                      )}
                    </div>

                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <AlertCircle size={14} /> Carência Leite (Dias)
                      </label>
                      <CampoNumero
                        casas={0}
                        className="tauze-input"
                        placeholder="Ex: 5"
                        value={formData.carencia_leite_dias}
                        onChange={(e) =>
                          setFormData({ ...formData, carencia_leite_dias: e.target.value })
                        }
                      />
                      {limitingProductInfo?.leite && (
                        <span
                          style={{
                            fontSize: '11px',
                            color: 'hsl(var(--text-muted))',
                            marginTop: '4px',
                            display: 'block',
                          }}
                        >
                          Maior carência do lote:{' '}
                          <strong style={{ color: 'hsl(var(--brand))' }}>
                            {limitingProductInfo.leite.dias} dias
                          </strong>{' '}
                          (<strong>{limitingProductInfo.leite.nome}</strong>)
                        </span>
                      )}
                    </div>
                  </>
                )}

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Calendar size={14} /> Data de Revisão
                  </label>
                  <input
                    className="tauze-input"
                    type="date"
                    value={formData.data_revisao}
                    onChange={(e) => setFormData({ ...formData, data_revisao: e.target.value })}
                  />
                </div>

                {!initialData && !ehProcedimento(formData.tipo) && (
                  <>
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <UserCheck size={14} /> Veterinário responsável
                        {exigeVet && <span style={{ color: '#dc2626' }}> *</span>}
                      </label>
                      <CampoTecnico
                        value={formData.veterinario}
                        onChange={(veterinario) => setFormData({ ...formData, veterinario })}
                      />
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <UserCheck size={14} /> Aplicador / Auxiliar
                      </label>
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder="Ex: Técnico de campo"
                        value={formData.aplicador}
                        onChange={(e) => setFormData({ ...formData, aplicador: e.target.value })}
                      />
                    </div>
                  </>
                )}

                <div className="tauze-input-grid grid-col-3">{blocoServico}</div>

                <CampoReceituario
                  produtoIds={[...itensValidos.map((p) => p.produto_id), formData.produto_id]}
                  dataManejo={formData.data_manejo}
                  value={formData.receituario}
                  onChange={(receituario) => setFormData({ ...formData, receituario })}
                />

                {/* SAN-07: com o lote escolhido do estoque em cada linha, o lote/validade padrão some. */}
                {!(itensValidos.length > 0 && itensValidos.every((p) => p.lote)) && (
                  <>
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <FileText size={14} /> Lote do frasco (padrão)
                      </label>
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder="Ex: L2406-A"
                        maxLength={60}
                        value={formData.lote_produto}
                        onChange={(e) => setFormData({ ...formData, lote_produto: e.target.value })}
                      />
                    </div>

                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <Calendar size={14} /> Validade do frasco (todos os itens)
                      </label>
                      <input
                        className="tauze-input"
                        type="date"
                        value={formData.validade_produto}
                        onChange={(e) =>
                          setFormData({ ...formData, validade_produto: e.target.value })
                        }
                      />
                    </div>
                  </>
                )}

                <div className="tauze-field-group" style={{ gridColumn: 'span 3' }}>
                  <label className="tauze-label">
                    <FileText size={14} /> Observações
                  </label>
                  <textarea
                    className="tauze-input tauze-textarea"
                    placeholder="Notas adicionais..."
                    value={formData.observacao}
                    onChange={(e) => setFormData({ ...formData, observacao: e.target.value })}
                    rows={2}
                  />
                </div>

                {/* PAINÉIS ORÃCULOS DE SANIDADE (RISCO E PREDIÇÃOO) */}
                {healthStats.bloqueioAbate && (
                  <div
                    style={{
                      gridColumn: 'span 3',
                      marginTop: '12px',
                      padding: '16px',
                      background: 'hsl(0 84% 60% / 0.1)',
                      border: '1.5px dashed hsl(0 84% 60% / 0.4)',
                      borderRadius: '12px',
                    }}
                  >
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                        color: 'hsl(0 84% 45%)',
                        fontWeight: 800,
                        fontSize: '13px',
                        marginBottom: '4px',
                      }}
                    >
                      <ShieldAlert size={18} /> Bloqueio para abate
                    </div>
                    <div
                      style={{
                        fontSize: '13px',
                        color: 'hsl(var(--text-main))',
                        lineHeight: '1.5',
                        marginTop: '8px',
                      }}
                    >
                      Pela carência informada (data do manejo + dias), o animal fica bloqueado até{' '}
                      <strong style={{ color: 'hsl(0 84% 45%)', fontWeight: 900 }}>
                        {healthStats.bloqueioAbateAte}
                      </strong>{' '}
                      (inclusive) e só está liberado para abate e venda a partir de{' '}
                      <strong style={{ color: 'hsl(0 84% 45%)', fontWeight: 900 }}>
                        {healthStats.bloqueioAbate}
                      </strong>
                      . É a mesma regra que o embarque (romaneio) aplica.
                    </div>
                  </div>
                )}

                {healthStats.bloqueioLeite && (
                  <div
                    style={{
                      gridColumn: 'span 3',
                      marginTop: '12px',
                      padding: '16px',
                      background: 'hsl(32 98% 60% / 0.1)',
                      border: '1.5px dashed hsl(32 98% 60% / 0.4)',
                      borderRadius: '12px',
                    }}
                  >
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                        color: 'hsl(32 98% 45%)',
                        fontWeight: 800,
                        fontSize: '13px',
                        marginBottom: '4px',
                      }}
                    >
                      <ShieldAlert size={18} /> BLOQUEIO PARA LEITE (DESCARTE)
                    </div>
                    <div
                      style={{
                        fontSize: '13px',
                        color: 'hsl(var(--text-main))',
                        lineHeight: '1.5',
                        marginTop: '8px',
                      }}
                    >
                      O descarte do leite está determinado até o dia{' '}
                      <strong style={{ color: 'hsl(32 98% 45%)', fontWeight: 900 }}>
                        {healthStats.bloqueioLeite}
                      </strong>
                      . Após esta data, o leite estará apto para ordenha e consumo.
                    </div>
                  </div>
                )}

                {healthStats.dataReforco && (
                  <div
                    style={{
                      gridColumn: 'span 3',
                      marginTop: '12px',
                      padding: '16px',
                      background: 'hsl(217 91% 60% / 0.1)',
                      border: '1.5px dashed hsl(217 91% 60% / 0.4)',
                      borderRadius: '12px',
                    }}
                  >
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                        color: 'hsl(217 91% 50%)',
                        fontWeight: 800,
                        fontSize: '13px',
                        marginBottom: '4px',
                      }}
                    >
                      <Calendar size={18} /> Reforço vacinal agendado
                    </div>
                    <div
                      style={{
                        fontSize: '13px',
                        color: 'hsl(var(--text-main))',
                        lineHeight: '1.5',
                        marginTop: '8px',
                      }}
                    >
                      Uma revacinação será cobrada na agenda sanitária da fazenda para o dia{' '}
                      <strong style={{ color: 'hsl(217 91% 50%)', fontWeight: 900 }}>
                        {healthStats.dataReforco}
                      </strong>
                      .
                    </div>
                  </div>
                )}
              </div>
            </div>
          )}
        </div>
      </div>
    </SidePanel>
  );
};
