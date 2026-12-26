import {
  arrobasVivas,
  cadastroDaEspecie,
  categoriasDaEspecie,
  daMesmaEspecie,
  nomeDaCategoria,
  RACAS_POR_ESPECIE,
  regrasDoAnimal,
  tiposDaEspecie,
  temAbate,
  usaMetasDoGado,
  type EspecieId,
} from '../../constants/especies';
import { lerTudo } from '../../utils/supabasePaging';
import { showValidationAlert } from '../../utils/validationAlert';
import React, { useState, useMemo, useCallback } from 'react';
import toast from 'react-hot-toast';
import { z } from 'zod';

import { Beef } from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { useRascunho } from '../../hooks/useFormDraft';
import { useCriacao } from '../../hooks/useCriacao';
import { harasContratado } from '../../utils/haras';
import { useFazendaPadrao } from '../../hooks/useFazendaPadrao';
import { supabase } from '../../lib/supabase';
import { cacheGet } from '../../lib/offlineCache';
import { chaveListaCampo, copiaMaisRecente, listaComCache } from '../../lib/listaComCache';
import { CHAVES_CAMPO } from '../../lib/modoCampo';
import { useTenant } from '../../contexts/TenantContext';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import {
  STATUS_REBANHO_VIVO,
  animalNoRebanho,
  calculateAnimalCategory,
  femeaAdultaSemParto,
  calculateIdadeMeses,
} from '../../utils/animalUtils';
import { getTodayStr } from '../../utils/date';
import { BasicInfoSection } from './AnimalFormSections/BasicInfoSection';
import { LocationSection, motivoPastoBloqueado } from './AnimalFormSections/LocationSection';
import { OriginSection } from './AnimalFormSections/OriginSection';
import { ZootecnicaSection } from './AnimalFormSections/ZootecnicaSection';
import { SectionBadge } from './SectionBadge';
import { telaForaDaEspecie } from '../../constants/telasPorEspecie';
import { textoDeNumero } from '../../utils/numeroDoTexto';
import { buscarAnimalPorBrinco } from '../../lib/animalPorBrinco';

// ─── RFID Formatter ──────────────────────────────────────────────────────────
const formatRFID = (value: string) => {
  if (!value) {
    return '';
  }
  const digits = value.replace(/\D/g, '');
  const limited = digits.slice(0, 15);
  let formatted = '';
  if (limited.length > 0) {
    formatted += limited.substring(0, 3);
  }
  if (limited.length > 3) {
    formatted += ` ${limited.substring(3, 7)}`;
  }
  if (limited.length > 7) {
    formatted += ` ${limited.substring(7, 11)}`;
  }
  if (limited.length > 11) {
    formatted += ` ${limited.substring(11, 15)}`;
  }
  return formatted;
};

// ─── Zod Schema para Validação de Regras de Negócio ──────────────────────────
const animalSchema = z.object({
  brinco: z.string().min(1, 'A identificação do animal é obrigatória.'),
  sexo: z.enum(['M', 'F'], { error: 'O Sexo é obrigatório.' }),
  peso_inicial: z.coerce
    .number()
    .min(0, 'O Peso de Entrada não pode ser negativo.')
    .max(1500, 'Peso de Entrada acima de 1.500 kg: confira o valor.')
    .optional(),
  raca: z.string().min(1, 'A Raça é obrigatória.'),
  fazenda_id: z.string().min(1, 'A Fazenda de Destino é obrigatória.'),
  data_nascimento: z
    .string()
    .optional()
    .refine(
      (val) => {
        if (!val) {
          return true;
        }
        // Evita datas futuras mantendo no timezone local
        const dataNascimento = new Date(val);
        dataNascimento.setHours(23, 59, 59, 999);
        return dataNascimento <= new Date();
      },
      { message: 'A Data de Nascimento não pode ser no futuro.' }
    ),
});

// ─── Initial State ────────────────────────────────────────────────────────────
// FIX #1 — moved to a constant so the form is always cleanly reset on open
const getInitialForm = (tenantSettings?: any, especieId?: string | null) => ({
  brinco: '',
  brinco_eletronico: '076',
  nome: '', // Nome/apelido do animal (opcional)
  raca: '',
  sexo: 'M',
  data_nascimento: '',
  idade_meses: '',
  data_entrada: getTodayStr(),
  castrado: false,
  data_castracao: '',
  fazenda_id: '',
  lote_id: '',
  pasto_id: '',
  status: 'ATIVO',
  quarentena_ate: '',
  peso_inicial: '',
  data_pesagem_entrada: getTodayStr(),
  pelagem: '',
  origem: 'Nascido',
  // Nascido na Fazenda
  mae_brinco: '',
  pai_brinco: '',
  mae_id: '',
  pai_id: '',
  pai_nome_externo: '',
  fornecedor_id: '',
  // Identificação oficial (SISBOV/PNIB) — REB-25
  id_oficial: '',
  id_oficial_tipo: '',
  id_oficial_data: '',
  // Idade informada em meses = data estimada (dia 15) — REB-40
  data_nascimento_estimada: false,
  // Comprado
  fornecedor: '',
  nota_fiscal: '',
  valor_compra: '',
  // Doação
  doador: '',
  tipo_parto: '',
  tipo_concepcao: '',
  // Zootécnica
  categoria: '',
  finalidade: temAbate(especieId) ? 'Corte' : '',
  // Tropa
  tipo_id: tiposDaEspecie(especieId)[0]?.id ?? '',
  funcao: '',
  registro_associacao: '',
  responsavel: '',
  haras_uso: '',
  haras_papel: '',
  haras_dono: '',
  ...cadastroDaEspecie(especieId),
});

/** Cavalo é conhecido pelo nome: sem marca, o nome maiúsculo é o que identifica o animal nas listas. */
const identificacaoDe = (d: { brinco?: string; nome?: string; especie_id?: string | null }) =>
  String(d.brinco ?? '').trim() ||
  (regrasDoAnimal(d.especie_id)?.identificaPeloNome
    ? String(d.nome ?? '')
        .trim()
        .toUpperCase()
    : '');

/** Potro cadastrado pelo parto sem nome: "CRIA-mãe-ano" sai assim que ele ganha nome ou marca. */
const codigoDeCriaSemNome = (d?: { brinco?: string | null; especie_id?: string | null } | null) =>
  d?.brinco &&
  regrasDoAnimal(d.especie_id)?.identificaPeloNome &&
  /^CRIA-.+-\d{2}(-\d+)?$/.test(d.brinco)
    ? d.brinco
    : '';

// ─── Types ────────────────────────────────────────────────────────────────────
interface AnimalFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void | Promise<unknown>;
  initialData?: any;
  loading?: boolean;
  /** @deprecated — mantido por compatibilidade com chamadores existentes */
  actionId?: number;
  /** Modo Campo > Nasceu: abre com a data de nascimento de hoje (pode ser trocada). */
  nascimentoHoje?: boolean;
}

// ─── Section Badge with progress indicator ───────────────────────────────────
// ─── Component ────────────────────────────────────────────────────────────────
export const AnimalForm: React.FC<AnimalFormProps> = ({
  isOpen,
  nascimentoHoje,
  onClose,
  onSubmit,
  initialData,
  loading: externalLoading,
}) => {
  const { activeTenantId, tenant } = useTenant();
  const { especieId: criacaoAberta } = useCriacao();
  const { pesoBoiGordo, pesoVaca, idadeVaca, carenciaAdubacaoDias } = useParametrosPecuaria();
  const limitesCategoria = { pesoBoiGordo, pesoVaca, idadeVaca };

  // FIX #1 — useState simples (sem persistência entre sessões)
  const [formData, setFormData] = useState(() => getInitialForm(tenant?.settings, criacaoAberta));

  // a lista não traz a espécie de quem está sendo editado: vale a da criação aberta
  const especieDoAnimal = initialData
    ? initialData.especie_id || criacaoAberta
    : formData.especie_id;

  const peloNome = !!regrasDoAnimal(especieDoAnimal)?.identificaPeloNome;

  // FIX #4 — flag que protege a categoria de ser sobrescrita pelo auto-suggest
  const [categoriaEditadaManualmente, setCategoriaEditadaManualmente] = useState(false);
  // V-18: fêmea adulta sem parto só vira "Vaca" se a pessoa disser que ela já pariu
  const [jaPariu, setJaPariu] = useState(false);
  const categoriaSemParto = nomeDaCategoria('jovem_femea', especieDoAnimal) ?? '';

  // FIX #5 — estado de validação de brinco duplicado
  const [duplicateBrinco, setDuplicateBrinco] = useState(false);
  const [fazendas, setFazendas] = useState<any[]>([]);
  const [pastos, setPastos] = useState<any[]>([]);
  const [lotes, setLotes] = useState<any[]>([]);
  const [racas, setRacas] = useState<any[]>([]);
  const [categorias, setCategorias] = useState<any[]>([]);
  const [fornecedores, setFornecedores] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const [loadingFazendas, setLoadingFazendas] = useState(false);
  const [loadingPastos, setLoadingPastos] = useState(false);
  const [loadingLotes, setLoadingLotes] = useState(false);

  // ── Sistema de Draft — chave dinâmica por tenant + contexto ─────────────────
  // Garante que cada contexto (novo cadastro vs edição de animal específico)
  // tenha seu próprio rascunho isolado, sem vazamento entre registros ou tenants.
  const draftKey = useMemo(() => {
    if (!activeTenantId) {
      return null;
    }
    return initialData?.id
      ? `draft_animal_${activeTenantId}_edit_${initialData.id}`
      : `draft_animal_${activeTenantId}_new`;
  }, [activeTenantId, initialData?.id]);

  // Só no cadastro novo: na edição o formulário sempre recarrega do banco.
  const { clearDraft } = useRascunho({
    chave: draftKey,
    ativo: isOpen && !!draftKey && !initialData,
    dados: formData,
    vale: (d) =>
      !!(
        d.brinco ||
        d.raca ||
        d.peso_inicial ||
        d.nome ||
        d.mae_brinco ||
        d.fornecedor ||
        d.valor_compra ||
        d.doador
      ),
    aoContinuar: (d) => {
      setFormData({ ...getInitialForm(tenant?.settings, criacaoAberta), ...d });
      setCategoriaEditadaManualmente(false);
      setDuplicateBrinco(false);
    },
  });

  // ── Início do formulário a cada abertura ──────────────────────────────────
  React.useEffect(() => {
    if (!isOpen) {
      return;
    }

    if (initialData) {
      // ── EDICAO: sempre carregar dados do banco, nunca do draft
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega os dados do animal ao abrir o formulário de edição
      setFormData({
        // quem não tem marca guarda o próprio nome na identificação: o campo da marca abre vazio
        brinco:
          identificacaoDe({
            nome: initialData.nome,
            especie_id: initialData.especie_id || criacaoAberta,
          }) === initialData.brinco || codigoDeCriaSemNome(initialData)
            ? ''
            : initialData.brinco || '',
        brinco_eletronico: initialData.brinco_eletronico
          ? formatRFID(initialData.brinco_eletronico)
          : '076',
        nome: initialData.nome || '',
        raca: initialData.raca || '',
        sexo: initialData.sexo || 'M',
        data_nascimento: initialData.data_nascimento || '',
        idade_meses: initialData.idade_meses || '',
        // Animal anterior ao PCT-20 pode ter a coluna vazia: a leitura cai no dia do cadastro
        data_entrada: String(initialData.data_entrada || initialData.created_at || '').slice(0, 10),
        data_pesagem_entrada: getTodayStr(),
        castrado: !!initialData.castrado,
        data_castracao: String(initialData.data_castracao || '').slice(0, 10),
        fazenda_id: initialData.fazenda_id || '',
        lote_id: initialData.lote_id || '',
        pasto_id: initialData.pasto_id || '',
        status: initialData.status || 'ATIVO',
        quarentena_ate: initialData.quarentena_ate || '',
        peso_inicial: initialData.peso_inicial ? textoDeNumero(initialData.peso_inicial) : '',
        pelagem: initialData.pelagem || '',
        origem: initialData.origem || 'Nascido',
        mae_brinco: initialData.mae_brinco || '',
        pai_brinco: initialData.pai_brinco || '',
        mae_id: initialData.mae_id || '',
        pai_id: initialData.pai_id || '',
        pai_nome_externo: initialData.pai_nome_externo || '',
        fornecedor_id: initialData.fornecedor_id || '',
        id_oficial: initialData.id_oficial || '',
        id_oficial_tipo: initialData.id_oficial_tipo || '',
        id_oficial_data: String(initialData.id_oficial_data || '').slice(0, 10),
        data_nascimento_estimada: !!initialData.data_nascimento_estimada,
        fornecedor: initialData.fornecedor || '',
        nota_fiscal: initialData.nota_fiscal || '',
        valor_compra: initialData.valor_compra ? textoDeNumero(initialData.valor_compra) : '',
        doador: initialData.doador || '',
        categoria: initialData.categoria || '',
        finalidade:
          initialData.finalidade ||
          (temAbate(initialData.especie_id || criacaoAberta) ? 'Corte' : ''),
        tipo_id:
          initialData.tipo_id ||
          tiposDaEspecie(initialData.especie_id || criacaoAberta)[0]?.id ||
          '',
        funcao: initialData.funcao || '',
        registro_associacao: initialData.registro_associacao || '',
        responsavel: initialData.responsavel || '',
        // cavalo antigo sem marca é de Lida; só no cadastro novo o vazio quer dizer "segue a mãe"
        haras_uso:
          initialData.haras_uso ||
          (initialData.id && initialData.especie_id === 'equino' && harasContratado(tenant)
            ? 'lida'
            : ''),
        haras_papel: initialData.haras_papel || '',
        haras_dono: initialData.haras_dono || '',
        ...cadastroDaEspecie(initialData.especie_id || criacaoAberta),
        ...(initialData.aptidao_id ? { aptidao_id: initialData.aptidao_id } : {}),
        tipo_parto: initialData.tipo_parto || '',
        tipo_concepcao: initialData.tipo_concepcao || '',
      });
      // REB-22: só protege a categoria quando ela foi mesmo definida à mão (senão a regra segue valendo)
      setCategoriaEditadaManualmente(!!initialData.categoria_manual);
      setJaPariu(initialData.categoria === nomeDaCategoria('matriz', initialData.especie_id));
      setDuplicateBrinco(false);
      return;
    }

    // Cadastro novo abre sempre limpo; havendo rascunho, o painel pergunta se é para continuar.
    setFormData({
      ...getInitialForm(tenant?.settings, criacaoAberta),
      ...(nascimentoHoje ? { data_nascimento: getTodayStr(), idade_meses: '0' } : {}),
    });
    setCategoriaEditadaManualmente(false);
    setDuplicateBrinco(false);
  }, [isOpen, initialData, nascimentoHoje]);

  useFazendaPadrao({
    ativo: isOpen && !initialData,
    fazendas,
    aplicar: (id) => setFormData((p: any) => (p.fazenda_id ? p : { ...p, fazenda_id: id })),
  });

  // ── Data Fetchers ─────────────────────────────────────────────────────────
  const fetchFazendas = async () => {
    if (!activeTenantId) {
      return;
    }
    setLoadingFazendas(true);
    try {
      // sem sinal, usa a cópia do aparelho (senão o nascimento não passa da fazenda)
      const { data } = await listaComCache<any>(
        chaveListaCampo('animal_fazendas', activeTenantId),
        () =>
          supabase.from('fazendas').select('id, nome').eq('tenant_id', activeTenantId).order('nome')
      );
      setFazendas(data || []);
    } catch (err) {
      console.error('[AnimalForm] Erro ao buscar fazendas:', err);
    } finally {
      setLoadingFazendas(false);
    }
  };

  /** Lotes ou pastos da fazenda; sem sinal, vale a cópia mais nova guardada no aparelho. */
  const listaDaFazenda = async (
    tipo: 'lotes' | 'pastos',
    fazendaId: string,
    buscar: () => PromiseLike<{ data: any[] | null; error?: unknown }>
  ): Promise<any[]> => {
    const chave = chaveListaCampo(`animal_${tipo}`, activeTenantId, fazendaId);
    const res = await listaComCache<any>(chave, buscar);
    if (res.data && !res.doCache) {
      return res.data;
    }
    const prontas = await Promise.all(
      [fazendaId, 'global'].map((escopo) =>
        cacheGet<any[]>(CHAVES_CAMPO[tipo](activeTenantId || '', escopo))
      )
    );
    const copia = copiaMaisRecente(await cacheGet<any[]>(chave), ...prontas);
    return (copia?.data || []).filter((x) => !x.fazenda_id || x.fazenda_id === fazendaId);
  };

  const fetchPastos = async (fazendaId: string) => {
    setLoadingPastos(true);
    try {
      // FIX #7 — adicionar filtro tenant_id para evitar vazamento multi-tenant
      const data = await listaDaFazenda('pastos', fazendaId, () =>
        supabase
          .from('pastos')
          .select('id, nome, status, data_ultima_fertilizacao, carencia_ate')
          .eq('tenant_id', activeTenantId)
          .eq('fazenda_id', fazendaId)
          .is('deleted_at', null)
          .order('nome')
      );
      setPastos(data);
    } finally {
      setLoadingPastos(false);
    }
  };

  const fetchLotes = async (fazendaId: string) => {
    setLoadingLotes(true);
    try {
      const data = await listaDaFazenda('lotes', fazendaId, () =>
        supabase
          .from('lotes')
          .select('id, nome, pasto_id, status, especie_id')
          .eq('tenant_id', activeTenantId)
          .eq('fazenda_id', fazendaId)
          .is('deleted_at', null)
          .in('status', ['ATIVO', 'Ativo'])
          .order('nome')
      );
      setLotes(
        data
          .filter((l) => String(l.status).toUpperCase() === 'ATIVO')
          .filter(daMesmaEspecie(especieDoAnimal))
      );
    } catch {
      setLotes([]);
    } finally {
      setLoadingLotes(false);
    }
  };

  const fetchRacas = async () => {
    if (!activeTenantId) {
      return;
    }
    // a lista de raças da empresa é do gado; as outras criações usam a da espécie
    if (!usaMetasDoGado(especieDoAnimal)) {
      setRacas([
        ...(RACAS_POR_ESPECIE[especieDoAnimal as EspecieId] ?? []).map((r) => ({ nome: r.raca })),
        { nome: 'Sem raça definida' },
      ]);
      return;
    }
    const { data } = await listaComCache<any>(chaveListaCampo('animal_racas', activeTenantId), () =>
      supabase
        .from('categorias_sistema')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('modulo', 'racas')
        .eq('is_active', true)
        .order('nome')
    );
    if (data) {
      setRacas(data);
      // Auto-preencher a raça padrão
      const defaultId = (tenant?.settings as Record<string, any>)?.default_raca_id;
      if (defaultId && !initialData) {
        // Se a raça ainda estiver vazia no formulário, aplicamos o padrão
        const defaultRaca = data.find((r) => r.id === defaultId);
        if (defaultRaca) {
          setFormData((prev) => {
            if (!prev.raca) {
              return { ...prev, raca: defaultRaca.nome };
            }
            return prev;
          });
        }
      }
    }
  };

  const fetchFornecedores = async () => {
    if (!activeTenantId) {
      return;
    }
    const { data } = await lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('is_supplier', true)
        .eq('status', 'ATIVO')
        .order('nome')
        .order('id')
    );
    if (data) {
      setFornecedores(data);
    }
  };

  const fetchCategorias = async () => {
    if (!activeTenantId) {
      return;
    }
    if (!usaMetasDoGado(especieDoAnimal)) {
      const nomes = [
        ...categoriasDaEspecie(especieDoAnimal).map((c) => c.nome),
        ...tiposDaEspecie(especieDoAnimal).flatMap((t) => [t.categoriaMacho, t.categoriaFemea]),
      ];
      setCategorias([...new Set(nomes)].filter(Boolean).map((nome) => ({ nome })));
      return;
    }
    const { data } = await supabase
      .from('categorias_sistema')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .eq('modulo', 'bovinocultura')
      .eq('is_active', true)
      .order('nome');
    if (data) {
      setCategorias(data);
    }
  };

  // ── Carregar dados ao abrir ────────────────────────────────────────────────
  React.useEffect(() => {
    if (isOpen && activeTenantId) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- as buscas marcam o estado de carregamento ao iniciar
      fetchFazendas();
      fetchRacas();
      fetchCategorias();
      fetchFornecedores();
    }
  }, [isOpen, activeTenantId, especieDoAnimal]);

  // ── Carregar pastos/lotes ao selecionar fazenda ───────────────────────────
  React.useEffect(() => {
    if (formData.fazenda_id) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- as buscas marcam o estado de carregamento ao iniciar
      fetchPastos(formData.fazenda_id);
      fetchLotes(formData.fazenda_id);
    } else {
      setPastos([]);
      setLotes([]);
    }
  }, [formData.fazenda_id]);

  // ── UX: Sincronizar Data de Nascimento <-> Idade em Meses ────────────────
  const handleIdadeChange = (meses: string) => {
    setFormData((prev) => {
      if (!meses) {
        return { ...prev, idade_meses: '', data_nascimento: '' };
      }
      const m = parseInt(meses);
      if (isNaN(m)) {
        return { ...prev, idade_meses: meses };
      }
      // REB-40: data estimada no dia 15 do mês (sem fuso: monta o texto AAAA-MM-DD direto)
      const ref = new Date();
      const alvo = new Date(ref.getFullYear(), ref.getMonth() - m, 15);
      const iso = `${alvo.getFullYear()}-${String(alvo.getMonth() + 1).padStart(2, '0')}-15`;
      return { ...prev, idade_meses: meses, data_nascimento: iso, data_nascimento_estimada: true };
    });
  };

  /** REB-24: procura mãe/pai pelo brinco no cadastro (mãe = fêmea, pai = macho). */
  const buscarGenitor = useCallback(
    async (brinco: string, sexo: 'M' | 'F') => {
      const b = brinco.trim();
      if (!b || !activeTenantId) {
        return null;
      }
      const r = await buscarAnimalPorBrinco(b, {
        tenantId: activeTenantId,
        fazendaId: formData.fazenda_id || null,
        sexo,
      }).catch(() => null);
      if (r?.tipo === 'ambiguo') {
        return { ambiguo: r.quantos };
      }
      return r?.tipo === 'achado' ? r.animal : null;
    },
    [activeTenantId, formData.fazenda_id]
  );

  const handleDataNascimentoChange = (dataStr: string) => {
    setFormData((prev) => {
      if (!dataStr) {
        return { ...prev, data_nascimento: '', idade_meses: '', data_nascimento_estimada: false };
      }
      // Criar data ao meio-dia para evitar que fuso horário (ex: GMT-3) altere o dia para o mês anterior
      const birth = new Date(`${dataStr}T12:00:00`);
      const now = new Date();

      if (isNaN(birth.getTime())) {
        return { ...prev, data_nascimento: dataStr };
      }

      let months = (now.getFullYear() - birth.getFullYear()) * 12;
      months -= birth.getMonth();
      months += now.getMonth();

      // Subtrai um mês se o dia atual for anterior ao dia de nascimento
      if (now.getDate() < birth.getDate()) {
        months--;
      }

      if (months < 0) {
        months = 0;
      }

      return {
        ...prev,
        data_nascimento: dataStr,
        idade_meses: months.toString(),
        data_nascimento_estimada: false,
      };
    });
  };

  // ── FIX #4: Auto-suggest de categoria — SOMENTE se não editado manualmente ─
  React.useEffect(() => {
    if (categoriaEditadaManualmente) {
      return;
    }
    if (!formData.data_nascimento && !formData.idade_meses) {
      return;
    }

    // Mesma regra do resto do sistema (calculateAnimalCategory + limites das Configurações).
    // Antes o formulário tinha uma regra própria: macho >36 meses virava "Boi Gordo" só pela
    // idade e fêmea >24 meses virava "Vaca" sem considerar peso nem os limites configurados.
    // Na edição o campo de idade vem vazio e o peso de hoje não é o de entrada.
    const months = parseInt(formData.idade_meses) || calculateIdadeMeses(formData.data_nascimento);
    const peso =
      Number(initialData?.peso_atual) ||
      parseFloat(String(formData.peso_inicial).replace(',', '.')) ||
      0;
    const calculada = calculateAnimalCategory(formData.sexo, peso, months, limitesCategoria, {
      finalidade: formData.finalidade,
      castrado: formData.castrado,
      partos: initialData?.numero_partos,
      especieId: especieDoAnimal,
      tipoId: formData.tipo_id,
    });
    const semParto = femeaAdultaSemParto(
      formData.sexo,
      months,
      initialData?.numero_partos,
      limitesCategoria,
      especieDoAnimal
    );
    const suggestedCat =
      calculada === 'N/I' ? '' : semParto && !jaPariu ? categoriaSemParto : calculada;

    if (suggestedCat && suggestedCat !== formData.categoria) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- categoria sugerida a partir de idade/sexo/peso (campo derivado)
      setFormData((prev) => ({ ...prev, categoria: suggestedCat }));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [
    formData.idade_meses,
    formData.data_nascimento,
    formData.sexo,
    formData.peso_inicial,
    formData.finalidade,
    formData.castrado,
    formData.tipo_id,
    categoriaEditadaManualmente,
    jaPariu,
    pesoBoiGordo,
    pesoVaca,
    idadeVaca,
  ]);

  // Nascido na fazenda entra no dia do nascimento (cadastro novo; o usuário ainda pode mudar a data)
  React.useEffect(() => {
    if (initialData || !isOpen) {
      return;
    }
    if (formData.origem === 'Nascido' && formData.data_nascimento) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- data de entrada derivada do nascimento
      setFormData((prev) =>
        prev.data_entrada === prev.data_nascimento
          ? prev
          : { ...prev, data_entrada: prev.data_nascimento }
      );
    }
  }, [formData.origem, formData.data_nascimento, initialData, isOpen]);

  // ── FIX #16: Criação de raça com toast informativo ────────────────────────
  const handleRacaChange = async (val: string) => {
    setFormData({ ...formData, raca: val });
    if (val && usaMetasDoGado(especieDoAnimal) && !racas.find((r) => r.nome === val)) {
      try {
        await supabase.from('categorias_sistema').insert({
          tenant_id: activeTenantId,
          modulo: 'racas',
          nome: val,
          is_active: true,
        });
        toast.success(`Raça "${val}" criada com sucesso.`);
        fetchRacas();
      } catch (e) {
        console.error('[AnimalForm] Erro ao criar raça:', e);
        toast.error('Erro ao salvar nova raça.');
      }
    }
  };

  // ── FIX #16: Criação de categoria com toast informativo + flag manual ──────
  const handleCategoriaChange = async (val: string) => {
    setCategoriaEditadaManualmente(true);
    setFormData({ ...formData, categoria: val });
    if (val && usaMetasDoGado(especieDoAnimal) && !categorias.find((c) => c.nome === val)) {
      try {
        await supabase.from('categorias_sistema').insert({
          tenant_id: activeTenantId,
          modulo: 'bovinocultura',
          nome: val,
          is_active: true,
        });
        toast.success(`Categoria "${val}" criada com sucesso.`);
        fetchCategorias();
      } catch (e) {
        console.error('[AnimalForm] Erro ao criar categoria:', e);
        toast.error('Erro ao salvar nova categoria.');
      }
    }
  };

  // ── FIX #5: Validação de brinco duplicado no onBlur ──────────────────────
  // Mesma regra do banco (ux_animais_brinco_rebanho_vivo): o número só está ocupado se for de um
  // animal vivo da mesma fazenda. Quem já saiu (ou está sendo corrigido depois da saída) não conta.
  const identificacao =
    identificacaoDe({ ...formData, especie_id: especieDoAnimal }) ||
    codigoDeCriaSemNome(initialData);
  const brincoEmUso = async (): Promise<boolean> => {
    if (
      !identificacao ||
      !activeTenantId ||
      !formData.fazenda_id ||
      (initialData?.id && !animalNoRebanho(initialData.status))
    ) {
      return false;
    }
    try {
      let query = supabase
        .from('animais')
        .select('id')
        .eq('tenant_id', activeTenantId)
        .eq('fazenda_id', formData.fazenda_id)
        .in('status', [...STATUS_REBANHO_VIVO])
        .is('deleted_at', null)
        .ilike('brinco', identificacao.replace(/[\\%_]/g, '\\$&'));

      // Em edição: excluir o próprio animal da verificação
      if (initialData?.id) {
        query = query.neq('id', initialData.id);
      }

      const { data } = await query.limit(1);
      return !!(data && data.length > 0);
    } catch {
      // Silently fail — não bloquear o usuário por erro de rede (o banco recusa do mesmo jeito)
      return false;
    }
  };

  const handleBrincoBlur = async () => {
    setDuplicateBrinco(await brincoEmUso());
  };

  // Trocou a fazenda: o mesmo número pode estar livre numa e ocupado na outra.
  React.useEffect(() => {
    if (!isOpen || !identificacao || !formData.fazenda_id) {
      return;
    }
    let cancelado = false;
    brincoEmUso().then((emUso) => {
      if (!cancelado) {
        setDuplicateBrinco(emUso);
      }
    });
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [formData.fazenda_id]);

  // ── Submit — limpa o draft ao salvar com sucesso ──────────────────────────
  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (duplicateBrinco) {
      toast.error(
        peloNome
          ? 'Já existe um animal vivo com este nome ou marca nesta fazenda. Use outro antes de continuar.'
          : 'Já existe um animal vivo com este brinco nesta fazenda. Verifique o número antes de continuar.'
      );
      return;
    }

    if (!initialData && String(formData.status || '').toUpperCase() === 'QUARENTENA') {
      if (!formData.quarentena_ate || formData.quarentena_ate <= getTodayStr()) {
        showValidationAlert('Informe até quando vai a quarentena (a partir de amanhã).');
        return;
      }
    }

    // Pasto em reforma/carência não recebe animais (o servidor bloqueia igual) — só vale se o pasto mudou
    if (formData.pasto_id && String(formData.pasto_id) !== String(initialData?.pasto_id ?? '')) {
      const pastoEscolhido = pastos.find((p) => String(p.id) === String(formData.pasto_id));
      const motivo = motivoPastoBloqueado(pastoEscolhido, carenciaAdubacaoDias);
      if (motivo) {
        toast.error(`O pasto "${pastoEscolhido.nome}" ${motivo} e não pode receber animais.`);
        return;
      }
    }

    // Data de entrada (REB-05): não futura e não anterior ao nascimento
    if (!formData.data_entrada) {
      showValidationAlert('Informe a data de entrada do animal na fazenda.');
      return;
    }
    if (formData.data_entrada > getTodayStr()) {
      showValidationAlert('A data de entrada não pode ser futura.');
      return;
    }
    if (formData.data_nascimento && formData.data_entrada < formData.data_nascimento) {
      showValidationAlert('A data de entrada não pode ser anterior ao nascimento.');
      return;
    }
    const dataPesagem = formData.data_pesagem_entrada || getTodayStr();
    if (!initialData && Number(formData.peso_inicial) > 0) {
      if (dataPesagem > getTodayStr() || dataPesagem < formData.data_entrada) {
        showValidationAlert(
          'A data da pesagem deve ficar entre a data de entrada do animal e hoje.'
        );
        return;
      }
    }

    // Validação de Regras de Negócio via Zod
    const dados = { ...formData, brinco: identificacao };
    const parsed = animalSchema.safeParse(dados);
    if (!parsed.success) {
      const issues = parsed.error?.issues || (parsed.error as any)?.errors;
      if (issues && issues.length > 0) {
        toast.error(
          <div>
            <strong style={{ display: 'block', marginBottom: '4px' }}>
              Verifique os campos obrigatórios:
            </strong>
            <ul style={{ margin: 0, paddingLeft: '18px', fontSize: '13px', lineHeight: '1.4' }}>
              {issues.map((err: any, idx: number) => (
                <li key={idx}>{err.message}</li>
              ))}
            </ul>
          </div>,
          { duration: 6000 }
        );
      } else {
        showValidationAlert('Preencha todos os campos obrigatórios.');
      }
      return;
    }

    setLoading(true);
    try {
      // Categoria escolhida à mão que difere da regra vale como manual (REB-11); senão a regra recalcula.
      const meses = parseInt(formData.idade_meses) || calculateIdadeMeses(formData.data_nascimento);
      const pesoCat =
        Number(initialData?.peso_atual) ||
        parseFloat(String(formData.peso_inicial).replace(',', '.')) ||
        0;
      const regra = calculateAnimalCategory(formData.sexo, pesoCat, meses, limitesCategoria, {
        finalidade: formData.finalidade,
        castrado: formData.castrado,
        partos: initialData?.numero_partos,
        especieId: especieDoAnimal,
        tipoId: formData.tipo_id,
      });
      // Só é manual quando o usuário escolheu (ou já estava assim): categoria velha não trava a regra.
      const categoriaManual =
        !!formData.categoria &&
        formData.categoria !== regra &&
        (categoriaEditadaManualmente ||
          // V-18: a idade diz "Vaca"; sem parto fica Novilha até o primeiro parto (o servidor promove)
          (formData.categoria === categoriaSemParto &&
            femeaAdultaSemParto(
              formData.sexo,
              meses,
              initialData?.numero_partos,
              limitesCategoria,
              especieDoAnimal
            )));
      await onSubmit({ ...dados, categoria_manual: categoriaManual });
      clearDraft(); // draft limpo apenas após sucesso
    } catch {
      // REB-23: o erro já foi mostrado por quem salvou; o rascunho fica para o usuário corrigir e reenviar
    } finally {
      setLoading(false);
    }
  };

  // R$/@ viva: 30 kg de peso vivo
  const custoArroba = useMemo(() => {
    const valor = parseFloat(formData.valor_compra);
    const peso = parseFloat(formData.peso_inicial);
    if (!isNaN(valor) && !isNaN(peso) && peso > 0) {
      const arrobas = arrobasVivas(peso, especieDoAnimal);
      return arrobas === null
        ? null
        : (valor / arrobas).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
    }
    return null;
  }, [formData.valor_compra, formData.peso_inicial, especieDoAnimal]);

  // ── FIX #14: Progresso das seções ────────────────────────────────────────
  // CORREÇÃO: s3 não pode usar `origem` como critério — ela sempre tem valor default.
  // s3 é considerada completa apenas se o usuário preencheu algum campo relevante da origem.
  const sectionProgress = useMemo(() => {
    const s3Nascido =
      formData.origem === 'Nascido' && !!(formData.mae_brinco || formData.pai_brinco);
    const s3Comprado =
      formData.origem === 'Comprado' && !!(formData.fornecedor || formData.valor_compra);
    const s3Doacao = formData.origem === 'Doação' && !!formData.doador;

    return {
      // cavalo não precisa de peso
      s1: !!(identificacao && formData.sexo && (peloNome || formData.peso_inicial)),
      s2: !!formData.fazenda_id,
      s3: s3Nascido || s3Comprado || s3Doacao,
      s4: !!(formData.categoria && (formData.finalidade || formData.funcao)),
    };
  }, [formData, identificacao, peloNome]);

  // ─────────────────────────────────────────────────────────────────────────
  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Animal' : 'Cadastrar Novo Animal'}
      subtitle="Insira as informações básicas para rastreabilidade."
      icon={Beef}
      loading={loading || externalLoading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Animal'}
      size="large"
    >
      {/* ══════════════════════════════════════════════════════════════════
          PASSO 01 — IDENTIFICAÇÃO BÁSICA
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <SectionBadge step="PASSO 01" label="Identificação Básica" complete={sectionProgress.s1} />

        <BasicInfoSection
          formData={formData}
          setFormData={setFormData}
          duplicateBrinco={duplicateBrinco}
          setDuplicateBrinco={setDuplicateBrinco}
          handleBrincoBlur={handleBrincoBlur}
          formatRFID={formatRFID}
          handleDataNascimentoChange={handleDataNascimentoChange}
          handleIdadeChange={handleIdadeChange}
          racas={racas}
          handleRacaChange={handleRacaChange}
          isEdit={!!initialData}
          peloNome={peloNome}
          tipos={tiposDaEspecie(especieDoAnimal)}
        />
      </section>

      {/* ══════════════════════════════════════════════════════════════════
          PASSO 02 — LOCALIZAÇÃO DO ANIMAL
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <SectionBadge step="PASSO 02" label="Localização do Animal" complete={sectionProgress.s2} />

        <LocationSection
          formData={formData}
          setFormData={setFormData}
          fazendas={fazendas}
          lotes={lotes}
          pastos={pastos}
          loadingFazendas={loadingFazendas}
          loadingLotes={loadingLotes}
          loadingPastos={loadingPastos}
          pastoOriginalId={initialData?.pasto_id}
          fazendaTravada={!!initialData?.fazenda_id}
          semLote={!!telaForaDaEspecie('/rebanho/lote', especieDoAnimal)}
          isEdit={!!initialData}
        />
      </section>

      {/* ══════════════════════════════════════════════════════════════════
          PASSO 03 — ORIGEM E GENEALOGIA
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <SectionBadge step="PASSO 03" label="Origem e Genealogia" complete={sectionProgress.s3} />

        <OriginSection
          formData={formData}
          setFormData={setFormData}
          custoArroba={custoArroba}
          fornecedores={fornecedores}
          buscarGenitor={buscarGenitor}
          peloNome={peloNome}
        />
      </section>

      {/* ══════════════════════════════════════════════════════════════════
          PASSO 04 — CLASSIFICAÇÃO ZOOTÉCNICA
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <SectionBadge
          step="PASSO 04"
          label={peloNome ? 'Função e Categoria' : 'Classificação Zootécnica'}
          complete={sectionProgress.s4}
        />

        <ZootecnicaSection
          formData={formData}
          setFormData={setFormData}
          categorias={categorias}
          categoriaEditadaManualmente={categoriaEditadaManualmente}
          handleCategoriaChange={handleCategoriaChange}
          onVoltarAutomatico={() => setCategoriaEditadaManualmente(false)}
          semParto={femeaAdultaSemParto(
            formData.sexo,
            parseInt(formData.idade_meses) || calculateIdadeMeses(formData.data_nascimento),
            initialData?.numero_partos,
            limitesCategoria,
            especieDoAnimal
          )}
          jaPariu={jaPariu}
          categoriaSemParto={categoriaSemParto}
          onJaPariu={(v) => {
            setJaPariu(v);
            setCategoriaEditadaManualmente(false);
          }}
          camposDaTropa={peloNome}
          comHaras={harasContratado(tenant)}
        />
      </section>
    </SidePanel>
  );
};
