/**
 * TenantContext.tsx
 * ─────────────────────────────────────────────────────────────────────────────
 * Context split em 3 domínios para minimizar re-renders:
 *
 *  ① TenantCoreContext   — tenant + tenantId + loading  (muda ao fazer login)
 *  ② TenantFarmContext   — fazenda/empresa ativa        (muda ao trocar fazenda)
 *  ③ TenantProfileContext — userProfile + actions       (muda raramente)
 *
 * RETROCOMPATIBILIDADE 100%:
 *   O hook `useTenant()` permanece idêntico — merge dos 3 contextos.
 *   Novos hooks focados disponíveis: useTenantCore, useTenantFarm, useTenantProfile.
 *   Zero mudanças necessárias nos consumidores existentes.
 *
 * @module TenantContext
 */

import React, {
  createContext,
  useContext,
  useState,
  useCallback,
  useRef,
  useMemo,
  type ReactNode,
  useEffect,
} from 'react';
import { supabase } from '../lib/supabase';
import { guardarConta, lerConta, semRede } from '../lib/contaOffline';
import { useAuth } from './AuthContext';
import { definirDonoDosRascunhos } from '../lib/rascunhos';
import { podeVisaoGlobal } from '../utils/farmAccess';
import { escolherFazendaInicial, lembrarFazenda, porNome } from '../utils/fazendaLembrada';
import { setUserContext, setTenantContext } from '../lib/sentry';
import { identifyUser } from '../lib/analytics';
import { calcularTeste } from '../utils/trial';
import { definirAssinaturaSemEscrita } from '../utils/erros';
import { definirEmitente } from '../utils/export';
import { normalizarStatusCliente } from '../utils/tenantStatus';
import { type UserProfile, type Tenant, type Company, type Farm } from '../types/tenant';
import {
  SUPORTE_STORAGE_KEY,
  acessoExpirado,
  lerAcessoSuporte,
  limparAcessoSuporte,
} from '../utils/suporteAcesso';
import { acessoSuporteVigenteNoServidor, sairDoModoSuporte } from '../lib/suporteAcesso';

// ─── Context Types ────────────────────────────────────────────────────────────

interface TenantCoreContextType {
  tenant: Tenant | null;
  activeTenantId: string | null;
  loading: boolean;
  isTrialExpired: boolean;
  trialDaysLeft: number | null;
}

/** Fazenda/empresa ativa — muda ao usuário trocar de fazenda */
interface TenantFarmContextType {
  activeFarm: Farm | null;
  activeFarmId: string | null;
  activeTenantId: string | null; // deriva de activeFarm?.tenantId ?? tenant?.id
  farms: Farm[];
  activeCompany: Company | null;
  companies: Company[];
  isGlobalMode: boolean;
  /** Pode alternar para "Visão Global" (admin ou perfil com global_view, sem restrição de fazendas, 2+ fazendas). */
  canGlobalView: boolean;
  setActiveFarm: (farm: Farm | null) => void;
  setActiveCompany: (company: Company) => void;
  setGlobalMode: (global: boolean) => void;
}

/** Perfil do usuário e ações de refresh — muda raramente */
interface TenantProfileContextType {
  userProfile: UserProfile | null;
  refreshProfile: () => Promise<void>;
  refreshData: () => Promise<void>;
}

/** Tipo completo retrocompatível — union dos 3 contextos */
export interface TenantContextType
  extends TenantCoreContextType, TenantFarmContextType, TenantProfileContextType {}

// ─── Contexts ─────────────────────────────────────────────────────────────────

const TenantCoreContext = createContext<TenantCoreContextType | undefined>(undefined);
const TenantFarmContext = createContext<TenantFarmContextType | undefined>(undefined);
const TenantProfileContext = createContext<TenantProfileContextType | undefined>(undefined);

// Contexto legado mantido para retrocompatibilidade com useTenant()
interface ContaGuardada {
  perfil: UserProfile;
  tenant: Tenant;
  empresas: Company[];
  fazendas: Farm[];
}

const paraEmpresa = (u: any): Company => ({
  id: u.id,
  name: u.nome,
  document: u.documento,
  type: u.tipo?.toLowerCase() || 'matriz',
  razao_social: u.razao_social,
});

const TenantContext = createContext<TenantContextType | undefined>(undefined);

// ─── Provider ─────────────────────────────────────────────────────────────────

export const TenantProvider: React.FC<{ children: ReactNode }> = ({ children }) => {
  const { user } = useAuth();

  // ── State ──────────────────────────────────────────────────────────────────
  const [companies, setCompanies] = useState<Company[]>([]);
  const [farms, setFarms] = useState<Farm[]>([]);
  const [activeCompany, setActiveCompany] = useState<Company | null>(null);
  const [fazendaEscolhida, setActiveFarmState] = useState<Farm | null>(null);
  const [tenant, setTenant] = useState<Tenant | null>(null);
  const [userProfile, setUserProfile] = useState<UserProfile | null>(null);
  const [loading, setLoading] = useState(true);
  const [globalModeSalvo, setIsGlobalMode] = useState<boolean>(() => {
    return localStorage.getItem('tauze_global_mode') === 'true';
  });

  // UX-01 / ADM-01: Visão Global só para quem pode e só com 2+ fazendas. O modo fica salvo no navegador;
  // se o usuário perdeu o direito (ou só há uma fazenda), vale a primeira fazenda, sem esperar efeito.
  const canGlobalView = useMemo(
    () => farms.length > 1 && podeVisaoGlobal(userProfile),
    [farms.length, userProfile]
  );
  const isGlobalMode = globalModeSalvo && (loading || canGlobalView);
  const activeFarm = useMemo(
    () => fazendaEscolhida ?? (isGlobalMode ? null : (farms[0] ?? null)),
    [fazendaEscolhida, isGlobalMode, farms]
  );

  // ── Computed (memoized para evitar referências novas a cada render) ─────────
  const activeFarmId = useMemo(
    () => (isGlobalMode ? null : (activeFarm?.id ?? null)),
    [isGlobalMode, activeFarm]
  );
  const activeTenantId = useMemo(
    () => activeFarm?.tenantId ?? tenant?.id ?? null,
    [activeFarm, tenant]
  );

  // O rascunho dos formulários é da pessoa e da fazenda abertas (UX-11).
  const usuarioId = user?.id;
  useEffect(() => {
    definirDonoDosRascunhos({ usuario: usuarioId, fazenda: activeFarmId });
  }, [usuarioId, activeFarmId]);

  // Teste grátis (SAAS-05): plano e fim do teste vêm da mesma coluna que o servidor usa (tenants.trial_ends_at).
  const { isTrialExpired, trialDaysLeft } = useMemo(() => {
    if (!tenant) {
      return { isTrialExpired: false, trialDaysLeft: null };
    }
    const { isTrialExpired: vencido, trialDaysLeft: dias } = calcularTeste(
      tenant.plano as string | null,
      tenant.trial_ends_at as string | null
    );
    return { isTrialExpired: vencido, trialDaysLeft: dias };
  }, [tenant]);

  // UX-08: o tradutor de erros acrescenta "Regularize em Administração › Assinatura" quando a assinatura não grava.
  useEffect(() => {
    const status = normalizarStatusCliente(tenant?.status);
    definirAssinaturaSemEscrita(!!tenant && (isTrialExpired || status !== 'ativo'));
  }, [tenant, isTrialExpired]);

  // cabeçalho dos PDFs com o nome e o documento da empresa
  useEffect(() => {
    definirEmitente(
      tenant ? { nome: tenant.nome as string, documento: (tenant as any).document } : null
    );
  }, [tenant]);

  // ── Actions ────────────────────────────────────────────────────────────────
  const setGlobalMode = useCallback((global: boolean) => {
    setIsGlobalMode(global);
    localStorage.setItem('tauze_global_mode', String(global));
    if (global) {
      setActiveFarmState(null);
    }
  }, []);

  const setActiveFarm = useCallback(
    (farm: Farm | null) => {
      setActiveFarmState(farm);
      if (farm) {
        lembrarFazenda(farm.tenantId, farm.id);
        setIsGlobalMode(false);
        localStorage.setItem('tauze_global_mode', 'false');
      } else {
        setGlobalMode(true);
      }
    },
    [setGlobalMode]
  );

  // a conta na tela veio da cópia do aparelho: reler quando o sinal voltar
  const daCopia = useRef(false);

  // ── Data fetching ──────────────────────────────────────────────────────────
  const fetchData = useCallback(
    async (signal?: AbortSignal) => {
      if (!user) {
        return;
      }
      // relendo por cima da cópia: sem spinner, para não fechar o que a pessoa está preenchendo
      if (!daCopia.current) {
        setLoading(true);
      }

      const acessoSuporte = lerAcessoSuporte();

      if (signal?.aborted) {
        return;
      }

      // sem rede: usa a cópia da conta guardada na última abertura com sinal
      const restaurar = async () => {
        const conta = await lerConta<ContaGuardada>(user.id);
        if (!conta) {
          return false;
        }
        setUserProfile(conta.perfil);
        setTenant(conta.tenant);
        setTenantContext(conta.tenant.id as string, conta.tenant.nome as string);
        setCompanies(conta.empresas);
        setActiveCompany(conta.empresas[0] ?? null);
        setFarms(conta.fazendas);
        setActiveFarmState(
          conta.fazendas.length > 0 && !globalModeSalvo
            ? escolherFazendaInicial(conta.tenant.id as string, conta.fazendas)
            : null
        );
        setLoading(false);
        daCopia.current = true;
        return true;
      };
      if (semRede() && (await restaurar())) {
        return;
      }

      const { data: profileData } = await supabase
        .from('profiles')
        .select(
          'id, role, tenant_id, full_name, email, settings, avatar_url, perfil_id, fazendas_permitidas, perfis_usuario(permissoes)'
        )
        .eq('id', user.id)
        .single();

      if (signal?.aborted) {
        return;
      }

      // servidor inalcançável (rede caiu sem o aparelho perceber)
      if (!profileData && (await restaurar())) {
        return;
      }

      const finalProfile = profileData as unknown as UserProfile | null;

      if (finalProfile) {
        setUserProfile(finalProfile);

        setUserContext(
          { id: user.id, email: user.email, role: finalProfile.role || 'user' },
          finalProfile.tenant_id || null
        );

        if (finalProfile.tenant_id) {
          identifyUser({ id: user.id, email: user.email, tenant_id: finalProfile.tenant_id });
        }
      }

      // Acesso do suporte (SAAS-12): vale só para super admin e só dentro do prazo de 60 minutos.
      let impersonateId: string | null = null;
      if (acessoSuporte && finalProfile) {
        if (finalProfile.role !== 'SAAS_ADMIN') {
          limparAcessoSuporte();
        } else if (acessoExpirado(acessoSuporte)) {
          await sairDoModoSuporte('expirado');
          return;
        } else if (!(await acessoSuporteVigenteNoServidor(acessoSuporte.tenantId))) {
          // O servidor já não reconhece o acesso (encerrado em outra aba, aberto outro cliente ou vencido):
          // sem sessão vigente o RLS nega os dados do cliente, então volta ao painel do dono.
          limparAcessoSuporte();
          window.location.replace('/saas/tenants');
          return;
        } else {
          impersonateId = acessoSuporte.tenantId;
        }
      }

      let tenantQuery = supabase.from('tenants').select('*');
      if (impersonateId) {
        tenantQuery = tenantQuery.eq('id', impersonateId);
      } else if (finalProfile?.tenant_id) {
        tenantQuery = tenantQuery.eq('id', finalProfile.tenant_id);
      } else {
        tenantQuery = tenantQuery.limit(1);
      }

      let { data: tenantData } = await tenantQuery.single();

      if (signal?.aborted) {
        return;
      }

      if (impersonateId && !tenantData) {
        console.warn(
          '[TenantContext] O tenant simulado não existe mais no banco (foi excluído). Limpando simulação.'
        );
        limparAcessoSuporte();

        if (finalProfile?.role === 'SAAS_ADMIN') {
          window.location.href = '/saas/tenants';
          return;
        }

        let fallbackQuery = supabase.from('tenants').select('*');
        if (finalProfile?.tenant_id) {
          fallbackQuery = fallbackQuery.eq('id', finalProfile.tenant_id);
        } else {
          fallbackQuery = fallbackQuery.limit(1);
        }
        const { data: fallbackData } = await fallbackQuery.single();
        tenantData = fallbackData;
      }

      if (import.meta.env.DEV) {
        console.debug('[TenantContext Debug]', {
          userEmail: user?.email,
          impersonateId,
          profileRole: finalProfile?.role,
          tenantIdLoaded: tenantData?.id,
          tenantNomeLoaded: tenantData?.nome,
        });
      }

      if (tenantData) {
        if (signal?.aborted) {
          return;
        }

        // Unidades + fazendas só dependem do tenant.id: disparam já, em paralelo
        // com plano/add-ons (antes eram 4 idas ao banco em série no boot).
        const orgPromise = Promise.all([
          supabase
            .from('unidades')
            .select('id, nome, documento, tipo, razao_social')
            .eq('tenant_id', tenantData.id),
          supabase
            .from('fazendas')
            .select(
              'id, unidade_id, tenant_id, nome, ie_produtor, area_total, area_ha, localizacao, peso_abate_kg, especies'
            )
            .eq('tenant_id', tenantData.id),
        ]);

        // Fetch plan details to enforce limits
        if (tenantData.plano) {
          // Plano e add-ons são independentes: uma ida ao banco só, em paralelo
          const [{ data: planData }, { data: activeAddons }] = await Promise.all([
            supabase.from('saas_plans').select('*').eq('name', tenantData.plano).maybeSingle(), // plano inexistente (ex.: "enterprise") não é erro: cai no fallback sem limite
            supabase
              .from('saas_tenant_addons')
              .select(
                `
              addon_id,
              saas_addons (
                metadata,
                type,
                name
              )
            `
              )
              .eq('tenant_id', tenantData.id)
              // SAAS-08: add-on cancelado segue valendo até o fim do ciclo já pago (current_period_end)
              .or(
                `status.eq.active,and(status.eq.canceled,current_period_end.gt.${new Date().toISOString()})`
              ),
          ]);

          const safePlanData = planData || {
            name: tenantData.plano || 'Free',
            users_limit: 1,
            animals_limit: 0,
            storage_limit: 1,
            modules: null, // Null signifies an unrestricted/legacy plan
          };

          let extraUsers = 0;
          let extraAnimals = 0;
          let extraStorage = 0;

          const activatedAddonModules: string[] = [];

          if (activeAddons) {
            activeAddons.forEach((item: any) => {
              const metadata = item.saas_addons?.metadata || {};

              if (metadata.users) {
                extraUsers += Number(metadata.users);
              }
              // pacote de outra criação não aumenta o limite do gado; o por criação vem do servidor
              if (metadata.animals && (metadata.criacao || 'bovinos') === 'bovinos') {
                extraAnimals += Number(metadata.animals);
              }
              if (metadata.storage_gb) {
                extraStorage += Number(metadata.storage_gb);
              }

              if (metadata.module_id) {
                activatedAddonModules.push(metadata.module_id);
                // Se for um submódulo (ex: "Bovinocultura:Animais"), garantimos que o pai ("Bovinocultura") também seja injetado
                if (metadata.module_id.includes(':')) {
                  const parent = metadata.module_id.split(':')[0];
                  if (!activatedAddonModules.includes(parent)) {
                    activatedAddonModules.push(parent);
                  }
                }
              }

              if (Array.isArray(metadata.combo_modules)) {
                metadata.combo_modules.forEach((modId: string) => {
                  if (!activatedAddonModules.includes(modId)) {
                    activatedAddonModules.push(modId);
                  }
                  if (modId.includes(':')) {
                    const parent = modId.split(':')[0];
                    if (!activatedAddonModules.includes(parent)) {
                      activatedAddonModules.push(parent);
                    }
                  }
                });
              }
            });
          }
          const baseModules = Array.isArray(safePlanData.modules)
            ? safePlanData.modules
            : safePlanData.modules === null
              ? null
              : [];
          const consolidatedModules =
            baseModules === null
              ? null
              : Array.from(new Set([...baseModules, ...activatedAddonModules]));

          tenantData.plan_details = {
            ...safePlanData,
            base_users_limit: safePlanData.users_limit || 0,
            base_animals_limit: safePlanData.animals_limit || 0,
            base_storage_limit: safePlanData.storage_gb || 0,
            // Consolidated limits
            users_limit: (safePlanData.users_limit || 0) + extraUsers,
            animals_limit: (safePlanData.animals_limit || 0) + extraAnimals,
            storage_limit: (safePlanData.storage_gb || 0) + extraStorage,
            modules: consolidatedModules,
            // o que foi contratado à parte: plano sem lista de módulos perderia esta informação acima
            modulos_adicionais: activatedAddonModules,
          };
        } // END of if(tenantData.plano)

        setTenant(tenantData as Tenant);
        setTenantContext(tenantData.id, tenantData.nome);

        // unidades + fazendas já foram disparadas acima, em paralelo com plano/add-ons
        const [unidadesResult, farmResult] = await orgPromise;

        if (signal?.aborted) {
          return;
        }

        if (unidadesResult.error) {
          console.error('[TenantContext] Erro ao buscar unidades:', unidadesResult.error);
        }
        if (farmResult.error) {
          console.error('[TenantContext] Erro ao buscar fazendas:', farmResult.error);
        }

        const unidadesData = unidadesResult.data;
        const farmData = farmResult.data;

        if (unidadesData) {
          const mappedCompanies: Company[] = unidadesData.map(paraEmpresa);
          setCompanies(mappedCompanies);
          setActiveCompany(mappedCompanies.length > 0 ? mappedCompanies[0] : null);
        } else {
          setCompanies([]);
          setActiveCompany(null);
        }

        if (farmData) {
          const mappedFarms: Farm[] = farmData
            .map((f) => ({
              id: f.id,
              companyId: f.unidade_id,
              tenantId: f.tenant_id,
              name: f.nome,
              registrationNumber: f.ie_produtor || '',
              totalArea: f.area_total || f.area_ha || 0,
              location: f.localizacao || '',
              pesoAbateKg: f.peso_abate_kg || 450,
              especies: f.especies,
            }))
            .sort(porNome);

          // Filtragem de permissão por fazenda é gerenciada pelas RLS policies do Supabase
          setFarms(mappedFarms);

          // cópia para abrir sem sinal (acesso de suporte não fica no aparelho)
          if (finalProfile && !impersonateId) {
            void guardarConta(user.id, {
              perfil: finalProfile,
              tenant: tenantData as Tenant,
              empresas: (unidadesData ?? []).map(paraEmpresa),
              fazendas: mappedFarms,
            } satisfies ContaGuardada);
          }

          // Auto-seleciona a primeira fazenda do tenant (se não estiver em visão global)
          if (mappedFarms.length > 0 && !globalModeSalvo) {
            setActiveFarmState(escolherFazendaInicial(tenantData.id as string, mappedFarms));
          } else {
            setActiveFarmState(null);
          }
        } else {
          setFarms([]);
          setActiveFarmState(null);
        }
      }
      // eslint-disable-next-line require-atomic-updates -- chegou dado do servidor: a tela deixa de ser cópia
      daCopia.current = false;
      setLoading(false);
    },
    // Depende só do ID: o objeto `user` é recriado a cada renovação de token/foco da janela, e isso
    // refazia o fetch com `loading=true`, trocando a tela por spinner nos guards e fechando
    // qualquer formulário aberto. Só id/email do usuário são usados aqui.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [user?.id]
  );

  const refreshProfile = useCallback(async () => {
    const { data } = await supabase
      .from('profiles')
      .select(
        'id, role, tenant_id, full_name, email, settings, avatar_url, perfil_id, fazendas_permitidas, perfis_usuario(permissoes)'
      )
      .eq('id', user?.id)
      .single();
    if (data) {
      setUserProfile(data as unknown as UserProfile);
    }
  }, [user?.id]);

  // ── Effects ────────────────────────────────────────────────────────────────
  useEffect(() => {
    const controller = new AbortController();
    Promise.resolve().then(() => {
      if (!controller.signal.aborted) {
        fetchData(controller.signal);
      }
    });
    return () => controller.abort();
  }, [fetchData]);

  // voltou o sinal: troca a cópia do aparelho pelos dados atuais (permissões, plano, fazendas)
  useEffect(() => {
    const aoVoltarSinal = () => {
      if (daCopia.current) {
        fetchData();
      }
    };
    window.addEventListener('online', aoVoltarSinal);
    return () => window.removeEventListener('online', aoVoltarSinal);
  }, [fetchData]);

  // Sincroniza a simulação de inquilino entre abas em tempo real
  useEffect(() => {
    const handleStorageChange = (e: StorageEvent) => {
      if (e.key === SUPORTE_STORAGE_KEY) {
        if (import.meta.env.DEV) {
          console.debug('[TenantContext] Sincronizando simulação entre abas...');
        }
        fetchData();
      }
    };
    window.addEventListener('storage', handleStorageChange);
    return () => window.removeEventListener('storage', handleStorageChange);
  }, [fetchData]);

  // ── Context values (memoized por domínio) ──────────────────────────────────

  const coreValue = useMemo<TenantCoreContextType>(
    () => ({ tenant, activeTenantId, loading, isTrialExpired, trialDaysLeft }),
    [tenant, activeTenantId, loading, isTrialExpired, trialDaysLeft]
  );

  const farmValue = useMemo<TenantFarmContextType>(
    () => ({
      activeFarm,
      activeFarmId,
      activeTenantId,
      farms,
      activeCompany,
      companies,
      isGlobalMode,
      canGlobalView,
      setActiveFarm,
      setActiveCompany,
      setGlobalMode,
    }),
    [
      activeFarm,
      activeFarmId,
      activeTenantId,
      farms,
      activeCompany,
      companies,
      isGlobalMode,
      canGlobalView,
      setActiveFarm,
      setActiveCompany,
      setGlobalMode,
    ]
  );

  const profileValue = useMemo<TenantProfileContextType>(
    () => ({
      userProfile,
      refreshProfile,
      refreshData: fetchData,
    }),
    [userProfile, refreshProfile, fetchData]
  );

  // Valor legado — merge dos 3 para retrocompatibilidade do useTenant()
  const legacyValue = useMemo<TenantContextType>(
    () => ({ ...coreValue, ...farmValue, ...profileValue }),
    [coreValue, farmValue, profileValue]
  );

  return (
    <TenantCoreContext.Provider value={coreValue}>
      <TenantFarmContext.Provider value={farmValue}>
        <TenantProfileContext.Provider value={profileValue}>
          <TenantContext.Provider value={legacyValue}>{children}</TenantContext.Provider>
        </TenantProfileContext.Provider>
      </TenantFarmContext.Provider>
    </TenantCoreContext.Provider>
  );
};

// ─── Hooks públicos ───────────────────────────────────────────────────────────

/**
 * Hook retrocompatível — mantém a interface original.
 * Todos os 80+ consumidores existentes funcionam sem nenhuma mudança.
 */
export const useTenant = (): TenantContextType => {
  const context = useContext(TenantContext);
  if (context === undefined) {
    throw new Error('useTenant must be used within a TenantProvider');
  }
  return context;
};

/**
 * Hook focado — apenas tenant + tenantId + loading.
 * Use em componentes que NÃO precisam saber da fazenda ativa (Layout, Header...).
 * Re-renderiza só quando o tenant mudar (não por troca de fazenda).
 */
export const useTenantCore = (): TenantCoreContextType => {
  const context = useContext(TenantCoreContext);
  if (context === undefined) {
    throw new Error('useTenantCore must be used within a TenantProvider');
  }
  return context;
};

/**
 * Hook focado — fazenda/empresa ativa + ações de seleção.
 * Use em formulários e filtros que mudam por seleção de fazenda.
 */
export const useTenantFarm = (): TenantFarmContextType => {
  const context = useContext(TenantFarmContext);
  if (context === undefined) {
    throw new Error('useTenantFarm must be used within a TenantProvider');
  }
  return context;
};

/**
 * Hook focado — perfil do usuário + refreshes.
 * Use em guards, profile pages e settings.
 */
export const useTenantProfile = (): TenantProfileContextType => {
  const context = useContext(TenantProfileContext);
  if (context === undefined) {
    throw new Error('useTenantProfile must be used within a TenantProvider');
  }
  return context;
};
