import { showValidationAlert } from '../../utils/validationAlert';
import React, { useState, useMemo, useCallback } from 'react';
import toast from 'react-hot-toast';
import { z } from 'zod';

import { Beef } from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { useRascunhoNoPainel } from '../Layout/painelContexto';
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
  brinco: z.string().min(1, 'A Identificação (Brinco) é obrigatória.'),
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
const getInitialForm = (tenantSettings?: any) => ({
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
  finalidade: 'Corte',
  especie_id: 'bovino',
  aptidao_id: 'corte',
});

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
  const { pesoBoiGordo, pesoVaca, idadeVaca, carenciaAdubacaoDias } = useParametrosPecuaria();
  const limitesCategoria = { pesoBoiGordo, pesoVaca, idadeVaca };

  // FIX #1 — useState simples (sem persistência entre sessões)
  const [formData, setFormData] = useState(() => getInitialForm(tenant?.settings));

  // FIX #4 — flag que protege a categoria de ser sobrescrita pelo auto-suggest
  const [categoriaEditadaManualmente, setCategoriaEditadaManualmente] = useState(false);
  // V-18: fêmea adulta sem parto só vira "Vaca" se a pessoa disser que ela já pariu
  const [jaPariu, setJaPariu] = useState(false);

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

  const clearDraft = useCallback(() => {
    if (draftKey) {
      sessionStorage.removeItem(draftKey);
    }
  }, [draftKey]);

  // Só no cadastro novo: na edição o formulário sempre recarrega do banco e o rascunho não volta.
  useRascunhoNoPainel(isOpen && !!draftKey && !initialData, {
    guardar: () => {
      if (draftKey) {
        sessionStorage.setItem(
          draftKey,
          JSON.stringify({ data: formData, savedAt: new Date().toISOString() })
        );
      }
    },
    descartar: clearDraft,
  });

  // Auto-save: persiste o rascunho no sessionStorage com debounce de 800ms
  // Isso garante que navegar para outra tela e voltar restaura o progresso
  React.useEffect(() => {
    if (!draftKey || !isOpen) {
      return;
    }
    const timeout = setTimeout(() => {
      const hasData =
        formData.brinco ||
        formData.raca ||
        formData.peso_inicial ||
        formData.nome ||
        formData.fazenda_id ||
        formData.mae_brinco ||
        formData.fornecedor ||
        formData.valor_compra ||
        formData.doador;
      if (hasData) {
        sessionStorage.setItem(
          draftKey,
          JSON.stringify({ data: formData, savedAt: new Date().toISOString() })
        );
      }
    }, 800);
    return () => clearTimeout(timeout);
  }, [formData, draftKey, isOpen]);

  // ── Reset + Draft Restore baseado em isOpen ───────────────────────────────
  React.useEffect(() => {
    if (!isOpen) {
      return;
    }

    if (initialData) {
      // ── EDICAO: sempre carregar dados do banco, nunca do draft
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega os dados do animal ao abrir o formulário de edição
      setFormData({
        brinco: initialData.brinco || '',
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
        peso_inicial: initialData.peso_inicial
          ? initialData.peso_inicial.toString().replace(/[^\d.-]/g, '')
          : '',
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
        valor_compra: initialData.valor_compra
          ? initialData.valor_compra.toString().replace(/[^\d.-]/g, '')
          : '',
        doador: initialData.doador || '',
        categoria: initialData.categoria || '',
        finalidade: initialData.finalidade || 'Corte',
        especie_id: initialData.especie_id || 'bovino',
        aptidao_id: initialData.aptidao_id || 'corte',
        tipo_parto: initialData.tipo_parto || '',
        tipo_concepcao: initialData.tipo_concepcao || '',
      });
      // REB-22: só protege a categoria quando ela foi mesmo definida à mão (senão a regra segue valendo)
      setCategoriaEditadaManualmente(!!initialData.categoria_manual);
      setJaPariu(initialData.categoria === 'Vaca');
      setDuplicateBrinco(false);
      return;
    }

    // ── NOVO CADASTRO: verificar se existe rascunho salvo ────────────────────
    if (draftKey) {
      try {
        const raw = sessionStorage.getItem(draftKey);
        if (raw) {
          const { data: draftData, savedAt } = JSON.parse(raw);
          const minutesAgo = Math.round((Date.now() - new Date(savedAt).getTime()) / 60_000);
          const hasData =
            draftData.brinco ||
            draftData.raca ||
            draftData.peso_inicial ||
            draftData.nome ||
            draftData.fazenda_id;

          if (hasData) {
            // Restaurar o rascunho imediatamente e mostrar toast de controle
            setFormData(draftData);
            setCategoriaEditadaManualmente(false);
            setDuplicateBrinco(false);

            const label =
              minutesAgo < 1
                ? 'agora mesmo'
                : minutesAgo === 1
                  ? 'há 1 minuto'
                  : `há ${minutesAgo} minutos`;

            toast(
              (t) => (
                <div style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                    <span style={{ fontSize: '16px' }}>📋</span>
                    <div>
                      <p style={{ fontWeight: 800, fontSize: '13px', margin: 0, color: '#1e293b' }}>
                        Rascunho restaurado
                      </p>
                      <p style={{ fontSize: '11px', color: '#64748b', margin: 0 }}>
                        Você tinha campos preenchidos ({label})
                      </p>
                    </div>
                  </div>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <button
                      onClick={() => toast.dismiss(t.id)}
                      style={{
                        flex: 1,
                        padding: '6px 0',
                        borderRadius: '8px',
                        border: 'none',
                        background: '#10b981',
                        color: 'white',
                        fontWeight: 800,
                        fontSize: '12px',
                        cursor: 'pointer',
                      }}
                    >
                      Manter
                    </button>
                    <button
                      onClick={() => {
                        clearDraft();
                        setFormData(getInitialForm(tenant?.settings));
                        setCategoriaEditadaManualmente(false);
                        toast.dismiss(t.id);
                      }}
                      style={{
                        flex: 1,
                        padding: '6px 0',
                        borderRadius: '8px',
                        border: '1px solid #e2e8f0',
                        background: 'white',
                        color: '#64748b',
                        fontWeight: 700,
                        fontSize: '12px',
                        cursor: 'pointer',
                      }}
                    >
                      Descartar
                    </button>
                  </div>
                </div>
              ),
              {
                id: 'draft-restore-animal',
                duration: 8000,
                style: {
                  maxWidth: '320px',
                  padding: '16px',
                  borderRadius: '16px',
                  border: '1px solid #e2e8f0',
                  boxShadow: '0 20px 40px rgba(0,0,0,0.12)',
                },
              }
            );
            return;
          }
        }
      } catch {
        // sessionStorage corrompido — continuar com form limpo
      }
    }

    // Sem rascunho: iniciar form limpo
    setFormData({
      ...getInitialForm(tenant?.settings),
      ...(nascimentoHoje ? { data_nascimento: getTodayStr(), idade_meses: '0' } : {}),
    });
    setCategoriaEditadaManualmente(false);
    setDuplicateBrinco(false);
  }, [isOpen, initialData, draftKey, nascimentoHoje]);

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
          .select('id, nome, pasto_id, status')
          .eq('tenant_id', activeTenantId)
          .eq('fazenda_id', fazendaId)
          .is('deleted_at', null)
          .in('status', ['ATIVO', 'Ativo'])
          .order('nome')
      );
      setLotes(data.filter((l) => String(l.status).toUpperCase() === 'ATIVO'));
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
    const { data } = await supabase
      .from('parceiros')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .eq('is_supplier', true)
      .eq('status', 'ATIVO')
      .order('nome');
    if (data) {
      setFornecedores(data);
    }
  };

  const fetchCategorias = async () => {
    if (!activeTenantId) {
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
  }, [isOpen, activeTenantId]);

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
      const { data } = await supabase
        .from('animais')
        .select('id, brinco, sexo, data_nascimento')
        .eq('tenant_id', activeTenantId)
        .eq('brinco', b)
        .is('deleted_at', null)
        .limit(1);
      const a = data?.[0];
      return a && a.sexo === sexo ? a : null;
    },
    [activeTenantId]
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
    });
    const semParto = femeaAdultaSemParto(
      formData.sexo,
      months,
      initialData?.numero_partos,
      limitesCategoria
    );
    const suggestedCat = calculada === 'N/I' ? '' : semParto && !jaPariu ? 'Novilha' : calculada;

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
    if (val && !racas.find((r) => r.nome === val)) {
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
    if (val && !categorias.find((c) => c.nome === val)) {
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
  const brincoEmUso = async (): Promise<boolean> => {
    if (
      !formData.brinco?.trim() ||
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
        .ilike('brinco', formData.brinco.trim().replace(/[\\%_]/g, '\\$&'));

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
    if (!isOpen || !formData.brinco?.trim() || !formData.fazenda_id) {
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
        'Já existe um animal vivo com este brinco nesta fazenda. Verifique o número antes de continuar.'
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
    const parsed = animalSchema.safeParse(formData);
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
      });
      // Só é manual quando o usuário escolheu (ou já estava assim): categoria velha não trava a regra.
      const categoriaManual =
        !!formData.categoria &&
        formData.categoria !== regra &&
        (categoriaEditadaManualmente ||
          // V-18: a idade diz "Vaca"; sem parto fica Novilha até o primeiro parto (o servidor promove)
          (formData.categoria === 'Novilha' &&
            femeaAdultaSemParto(
              formData.sexo,
              meses,
              initialData?.numero_partos,
              limitesCategoria
            )));
      await onSubmit({ ...formData, categoria_manual: categoriaManual });
      clearDraft(); // draft limpo apenas após sucesso
      toast.dismiss('draft-restore-animal');
    } catch {
      // REB-23: o erro já foi mostrado por quem salvou; o rascunho fica para o usuário corrigir e reenviar
    } finally {
      setLoading(false);
    }
  };

  // ── FIX #6: Cálculo correto — 1 arroba bovina = 15kg (peso vivo) ─────────
  const custoArroba = useMemo(() => {
    const valor = parseFloat(formData.valor_compra);
    const peso = parseFloat(formData.peso_inicial);
    if (!isNaN(valor) && !isNaN(peso) && peso > 0) {
      const arrobas = peso / 30; // R$/@ viva: 1 @ = 30 kg de peso vivo (carcaça seria 15 kg)
      return (valor / arrobas).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
    }
    return null;
  }, [formData.valor_compra, formData.peso_inicial]);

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
      s1: !!(formData.brinco && formData.sexo && formData.peso_inicial),
      s2: !!formData.fazenda_id,
      s3: s3Nascido || s3Comprado || s3Doacao,
      s4: !!(formData.categoria && formData.finalidade),
    };
  }, [formData]);

  // ─────────────────────────────────────────────────────────────────────────
  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        toast.dismiss('draft-restore-animal');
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
        />
      </section>

      {/* ══════════════════════════════════════════════════════════════════
          PASSO 04 — CLASSIFICAÇÃO ZOOTÉCNICA
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <SectionBadge
          step="PASSO 04"
          label="Classificação Zootécnica"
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
            limitesCategoria
          )}
          jaPariu={jaPariu}
          onJaPariu={(v) => {
            setJaPariu(v);
            setCategoriaEditadaManualmente(false);
          }}
        />
      </section>
    </SidePanel>
  );
};
