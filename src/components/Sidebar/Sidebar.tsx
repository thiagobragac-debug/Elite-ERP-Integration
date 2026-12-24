import React, { useState, useEffect, useMemo, useCallback } from 'react';
import { ehPerfilDeCampo, filtrarMenuPorAcesso } from '../../utils/menuAcesso';
import {
  Home,
  Beef,
  Trees,
  HelpCircle,
  Settings,
  Activity,
  Truck,
  ShoppingCart,
  TrendingUp,
  Package,
  Wallet,
  ChevronDown,
  ChevronRight,
  FileText,
  Globe,
  Building2,
  ChevronLeft,
  BarChart3,
  ClipboardCheck,
  X,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { Link, useLocation } from 'react-router-dom';
import { useTenantFarm, useTenantProfile, useTenantCore } from '../../contexts/TenantContext';
import { supabase } from '../../lib/supabase';
import { useSidebarAlerts } from '../../hooks/useSidebarAlerts';
import { useFrotaAlerts } from '../../hooks/useFrotaAlerts';
import { usePermissions } from '../../hooks/usePermissions';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
import { PrepararParaCampo } from './PrepararParaCampo';
import './Sidebar.css';

/** Preferências de alerta da sidebar — tipagem explícita */
interface AlertPrefs {
  enabled: boolean;
  lotes: boolean;
  financeiro: boolean;
  sanidade: boolean;
  configuracoes: boolean;
}

const DEFAULT_ALERT_PREFS: AlertPrefs = {
  enabled: true,
  lotes: true,
  financeiro: true,
  sanidade: true,
  configuracoes: true,
};

interface SubItem {
  title: string;
  href: string;
  permission?: string;
  anyOf?: string[];
  /** Só aparece para quem pode lançar. */
  escrita?: boolean;
  /** Permissão de leitura da rota, além da permissão da tarefa. */
  tambem?: string;
  plano?: string;
}

interface NavItem {
  /** Nome do módulo no plano contratado: não mudar (planModules.ts compara por ele). */
  title: string;
  /** Nome mostrado no menu, quando é mais simples que o do plano. */
  rotulo?: string;
  /** "Módulo:Tela" no plano, quando o item não é um módulo. */
  plano?: string;
  icon: React.ElementType;
  href?: string;
  permission?: string;
  /** Só para quem aprova (e não vê a Administração, onde a Central também aparece). */
  soAprovador?: boolean;
  subItems?: SubItem[];
}

/** Tarefas do dia a dia no curral (UX-04). O mesmo grupo alimenta o botão "Lançar" do celular. */
const TAREFAS_DO_CAMPO: SubItem[] = [
  {
    title: 'Todas as tarefas',
    href: '/bovinocultura/campo',
    permission: 'bovinocultura_animais',
    plano: 'Bovinocultura:Modo Campo',
  },
  {
    title: 'Pesar',
    href: '/bovinocultura/campo?tarefa=pesar',
    permission: 'bovinocultura_pesagem',
    plano: 'Bovinocultura:Pesagens & GMD',
  },
  {
    title: 'Manejo (vacina e remédio)',
    href: '/bovinocultura/campo?tarefa=tratar',
    permission: 'bovinocultura_sanidade',
    plano: 'Bovinocultura:Sanidade',
  },
  {
    title: 'Nasceu',
    href: '/bovinocultura/campo?tarefa=nasceu',
    permission: 'bovinocultura_animais',
    plano: 'Bovinocultura:Animais',
  },
  {
    title: 'Morreu',
    href: '/bovinocultura/campo?tarefa=morreu',
    permission: 'bovinocultura_animais',
    plano: 'Bovinocultura:Animais',
  },
  {
    title: 'Mudar lote',
    href: '/bovinocultura/campo?tarefa=apartar',
    permission: 'bovinocultura_lotes',
    plano: 'Bovinocultura:Lotes',
  },
  {
    title: 'Mudar de pasto',
    href: '/bovinocultura/campo?tarefa=mover',
    permission: 'bovinocultura_pastos',
    plano: 'Bovinocultura:Pastos',
  },
  {
    title: 'Trato',
    href: '/bovinocultura/nutricao?lancar=1',
    permission: 'bovinocultura_nutricao',
    plano: 'Bovinocultura:Nutrição',
  },
  {
    title: 'Nota de cocho',
    href: '/bovinocultura/campo?tarefa=cocho',
    permission: 'bovinocultura_nutricao',
    plano: 'Bovinocultura:Nutrição',
  },
  {
    title: 'Abastecer',
    href: '/frota/campo?tarefa=abastecer',
    permission: 'frota_abastecimento',
    plano: 'Máquina & Frota:Abastecimentos',
  },
].map((t) => ({
  ...t,
  escrita: true,
  // a rota do Modo Campo é guardada pela permissão de Animais
  tambem: t.href.startsWith('/bovinocultura/campo') ? 'bovinocultura_animais' : undefined,
}));

export const menuItems: NavItem[] = [
  { title: 'Dashboard', rotulo: 'Início', icon: Home, href: '/painel' },
  { title: 'Aprovações', icon: ClipboardCheck, href: '/aprovacoes', soAprovador: true },
  {
    // a rotina de quem está no curral, cada tarefa a um toque; cada linha segue o plano da tela dela
    title: 'Campo',
    icon: Beef,
    subItems: TAREFAS_DO_CAMPO,
  },
  {
    title: 'Bovinocultura',
    rotulo: 'Rebanho',
    icon: Activity,
    permission: 'bovinocultura',
    subItems: [
      {
        title: 'Painel do rebanho',
        href: '/bovinocultura/dashboard',
        permission: 'bovinocultura_dashboard',
      },
      { title: 'Animais', href: '/bovinocultura/animal', permission: 'bovinocultura_animais' },
      {
        title: 'Evolução do rebanho',
        href: '/bovinocultura/evolucao',
        permission: 'bovinocultura_animais',
      },
      {
        title: 'Indicadores do rebanho',
        href: '/bovinocultura/indicadores',
        permission: 'bovinocultura_dashboard',
      },
      { title: 'Lotes', href: '/bovinocultura/lote', permission: 'bovinocultura_lotes' },
      {
        title: 'Pesagens & GMD',
        href: '/bovinocultura/pesagem',
        permission: 'bovinocultura_pesagem',
      },
      { title: 'Nutrição', href: '/bovinocultura/nutricao', permission: 'bovinocultura_nutricao' },
      { title: 'Sanidade', href: '/bovinocultura/sanidade', permission: 'bovinocultura_sanidade' },
      {
        title: 'Reprodução',
        href: '/bovinocultura/reproducao',
        permission: 'bovinocultura_reproducao',
      },
      {
        title: 'Confinamento',
        href: '/bovinocultura/confinamento',
        permission: 'bovinocultura_confinamento',
      },
      {
        title: 'Compras & Entrada',
        href: '/bovinocultura/compras',
        permission: 'bovinocultura_compras',
      },
      {
        title: 'Embarques & Romaneios',
        href: '/bovinocultura/romaneios',
        permission: 'bovinocultura_romaneios',
      },
    ],
  },
  {
    title: 'Pastos',
    icon: Trees,
    href: '/bovinocultura/pasto',
    permission: 'bovinocultura_pastos',
    plano: 'Bovinocultura:Pastos',
  },
  {
    title: 'Estoque',
    icon: Package,
    permission: 'logistica',
    subItems: [
      { title: 'Painel', href: '/estoque/dashboard' },
      { title: 'Insumos e Serviços', href: '/estoque/insumo', permission: 'logistica_armazens' },
      { title: 'Depósitos', href: '/estoque/deposito', permission: 'logistica_armazens' },
      { title: 'Movimentações', href: '/estoque/movimentacao' },
      { title: 'Lotes e validades', href: '/estoque/lotes' },
      { title: 'Requisições de materiais', href: '/estoque/requisicoes' },
      { title: 'Recebimento de compras', href: '/estoque/recebimento' },
      { title: 'Ficha do item', href: '/estoque/ficha' },
      { title: 'Posição em data', href: '/estoque/posicao' },
      { title: 'Rastreabilidade de lote', href: '/estoque/rastreabilidade' },
      { title: 'Inventário', href: '/estoque/inventario' },
    ],
  },
  {
    title: 'Compra & Cotação',
    rotulo: 'Compras',
    icon: ShoppingCart,
    permission: 'compras',
    subItems: [
      { title: 'Painel', href: '/compras/dashboard' },
      { title: 'Fornecedores', href: '/compras/fornecedores', permission: 'compras_fornecedores' },
      {
        title: 'Solicitações de Compra',
        href: '/compras/solicitacao',
        permission: 'compras_pedidos',
      },
      { title: 'Mapas de Cotação', href: '/compras/cotacao', permission: 'compras_pedidos' },
      { title: 'Pedidos de Compra', href: '/compras/pedido', permission: 'compras_pedidos' },
      { title: 'Notas Fiscais de Entrada', href: '/compras/nota' },
    ],
  },
  {
    title: 'Venda & CRM',
    rotulo: 'Vendas',
    icon: TrendingUp,
    permission: 'comercial',
    subItems: [
      { title: 'Painel', href: '/vendas/dashboard' },
      { title: 'Clientes', href: '/vendas/parceiros', permission: 'comercial_clientes' },
      { title: 'Pedidos de Venda', href: '/vendas/pedido', permission: 'comercial_pedidos' },
      { title: 'Contratos & Hedge', href: '/vendas/contrato', permission: 'comercial_pedidos' },
      { title: 'Notas Fiscais de Saída', href: '/vendas/notas' },
    ],
  },
  {
    title: 'Financeiro & Banco',
    rotulo: 'Financeiro',
    icon: Wallet,
    permission: 'financeiro',
    subItems: [
      {
        title: 'Painel',
        href: '/financeiro/intelligence',
        permission: 'financeiro_dashboard',
      },
      { title: 'Fluxo de Caixa', href: '/financeiro/fluxo' },
      { title: 'Resultado (DRE)', href: '/financeiro/dre' },
      { title: 'Contas Bancárias', href: '/financeiro/contas', permission: 'financeiro_bancos' },
      { title: 'Contas a Pagar', href: '/financeiro/pagar', permission: 'financeiro_operacoes' },
      {
        title: 'Contas a Receber',
        href: '/financeiro/receber',
        permission: 'financeiro_operacoes',
      },
      {
        title: 'Adiantamentos',
        href: '/financeiro/adiantamentos',
        permission: 'financeiro_operacoes',
      },
      {
        title: 'Conciliação Bancária',
        href: '/financeiro/conciliacao',
        permission: 'financeiro_bancos',
      },
      { title: 'LCDPR', href: '/financeiro/lcdpr' },
    ],
  },
  {
    title: 'Máquina & Frota',
    rotulo: 'Máquinas',
    icon: Truck,
    permission: 'frota',
    subItems: [
      { title: 'Painel', href: '/frota/dashboard' },
      { title: 'Máquinas no campo', href: '/frota/campo' },
      { title: 'Máquinas & Equipamentos', href: '/frota/maquina' },
      { title: 'Abastecimentos', href: '/frota/abastecimento', permission: 'frota_abastecimento' },
      { title: 'Manutenções', href: '/frota/manutencao', permission: 'frota_manutencao' },
    ],
  },
  {
    title: 'Mercado',
    icon: Globe,
    permission: 'mercado',
    subItems: [
      { title: 'Cotações', href: '/mercado/indicadores' },
      { title: 'Gráficos e médias', href: '/mercado/analise' },
      { title: 'Sazonalidade', href: '/mercado/sazonalidade' },
      { title: 'Ofertas por praça', href: '/mercado/ofertas' },
      { title: 'Calculadora de Base', href: '/mercado/b3' },
    ],
  },
  { title: 'Relatórios', icon: FileText, href: '/relatorios' },
  {
    title: 'Administração',
    icon: Settings,
    permission: 'admin',
    subItems: [
      {
        title: 'Painel',
        href: '/admin/intelligence',
        permission: 'admin_users',
        anyOf: ['admin_users', 'admin_config'],
      },
      { title: 'Aprovações', href: '/aprovacoes', permission: 'admin_config' },
      { title: 'Usuários', href: '/admin/usuarios', permission: 'admin_users' },
      { title: 'Empresas & Fazendas', href: '/admin/config', permission: 'admin_config' },
      { title: 'Configurações', href: '/admin/configuracoes', permission: 'admin_config' },
      {
        title: 'Configuração fiscal',
        href: '/admin/configuracao-fiscal',
        permission: 'admin_config',
      },
      { title: 'Assinatura & Planos', href: '/admin/assinatura', permission: 'admin_billing' },
      { title: 'Integrações', href: '/admin/integracoes', permission: 'admin_config' },
      {
        title: 'Contabilidade',
        href: '/admin/contabilidade',
        permission: 'financeiro',
      },
      { title: 'Logs de Auditoria', href: '/admin/auditoria', permission: 'admin_audit' },
    ],
  },
];

/** Maps URL prefix → sidebar module title */
const routeToModule: Record<string, string> = {
  '/admin': 'Administração',
  '/bovinocultura': 'Bovinocultura',
  '/frota': 'Máquina & Frota',
  '/compras': 'Compra & Cotação',
  '/vendas': 'Venda & CRM',
  '/estoque': 'Estoque',
  '/financeiro': 'Financeiro & Banco',
};

/** Returns the module title that matches the current pathname, or empty string */
const getModuleFromPath = (pathname: string): string => {
  if (/^\/(bovinocultura|frota)\/campo/.test(pathname)) {
    return 'Campo';
  }
  if (pathname.startsWith('/bovinocultura/pasto')) {
    return '';
  }
  const match = Object.entries(routeToModule).find(([prefix]) => pathname.startsWith(prefix));
  return match ? match[1] : '';
};

/** Atalho com parâmetro (Pesar, Morreu) só acende com a tarefa certa aberta. */
const ehATelaAtual = (href: string, atual: { pathname: string; search: string }): boolean =>
  href.includes('?') ? href === atual.pathname + atual.search : href === atual.pathname;

// ─── AlertBadge ─────────────────────────────────────────────────────────────
// Componente memoizado para badges de alerta na sidebar
interface AlertBadgeProps {
  count: number;
  color?: string;
  textColor?: string;
}
const AlertBadge = React.memo<AlertBadgeProps>(
  ({ count, color = '#ef4444', textColor = 'white' }) => (
    <span
      style={{
        background: color,
        color: textColor,
        padding: '1px 5px',
        borderRadius: '4px',
        fontSize: '9px',
        fontWeight: 900,
        minWidth: '16px',
        textAlign: 'center',
      }}
    >
      {count}
    </span>
  )
);
AlertBadge.displayName = 'AlertBadge';

interface SidebarProps {
  isCollapsed?: boolean;
  onToggleCollapse?: () => void;
  /** Tela estreita: a sidebar vira gaveta fora da tela. */
  isMobile?: boolean;
  isMobileOpen?: boolean;
  onCloseMobile?: () => void;
}

export const Sidebar: React.FC<SidebarProps> = React.memo(
  ({ isCollapsed, onToggleCollapse, isMobile = false, isMobileOpen = false, onCloseMobile }) => {
    const location = useLocation();
    const { settings } = useSystemSettings();
    const baseSystemName = settings.system_name || 'Tauze';

    // On first render, open only the module that matches the current URL.
    // This makes F5 / direct navigation behave correctly.
    const [openMenus, setOpenMenus] = useState<string[]>(() => {
      const active = getModuleFromPath(location.pathname);
      return active ? [active] : [];
    });

    const [isFarmSelectorOpen, setIsFarmSelectorOpen] = useState(false);
    const {
      activeFarm,
      farms,
      setActiveFarm,
      isGlobalMode,
      canGlobalView,
      setGlobalMode,
      activeTenantId,
    } = useTenantFarm();
    const { tenant } = useTenantCore();
    const { userProfile } = useTenantProfile();
    const [pendingApprovals, setPendingApprovals] = useState(0);

    const { alerts } = useSidebarAlerts();
    const { preventivasVencidas } = useFrotaAlerts();
    const alertPrefs = useMemo<AlertPrefs>(() => {
      // Configurações › Sistema grava para a empresa toda; o do perfil é de antes
      const raw = (tenant?.settings?.sidebar_alerts ?? userProfile?.settings?.sidebar_alerts) as
        | Partial<AlertPrefs>
        | undefined;
      if (!raw) {
        return DEFAULT_ALERT_PREFS;
      }
      return { ...DEFAULT_ALERT_PREFS, ...raw };
    }, [tenant?.settings, userProfile?.settings]);

    useEffect(() => {
      if (!activeTenantId) {
        return;
      }
      const fetchPending = async () => {
        const { count } = await supabase
          .from('approval_queue')
          .select('*', { count: 'exact', head: true })
          .eq('tenant_id', activeTenantId)
          .eq('status', 'pending');

        setPendingApprovals(count || 0);
      };
      fetchPending();

      const subscription = supabase
        .channel('approval-queue-sidebar')
        .on(
          'postgres_changes',
          {
            event: '*',
            schema: 'public',
            table: 'approval_queue',
            filter: `tenant_id=eq.${activeTenantId}`,
          },
          fetchPending
        )
        .subscribe();

      return () => {
        subscription.unsubscribe();
      };
    }, [activeTenantId]);

    // Helper para checar permissão (agora utiliza a Matriz de CRUD)
    const { can } = usePermissions();

    // Dynamically compute the menu items the user has access to
    const filteredMenuItems = useMemo(
      () => filtrarMenuPorAcesso(menuItems, { can, tenant }),
      [tenant, can]
    );

    // When the user navigates to a new module section, automatically open it
    // (but don't close others — let the user manage that with clicks).
    useEffect(() => {
      const active = getModuleFromPath(location.pathname);
      if (active) {
        setOpenMenus((prev) => (prev.includes(active) ? prev : [...prev, active]));
      }
    }, [location.pathname]);

    // Derive module name and icon from current route
    const { moduleName, ModuleIcon, moduleBg } = React.useMemo(() => {
      const path = location.pathname;
      if (path.startsWith('/frota')) {
        return { moduleName: 'Frota', ModuleIcon: Truck, moduleBg: '#0f172a' };
      }
      if (path.startsWith('/compras')) {
        return { moduleName: 'Compras', ModuleIcon: ShoppingCart, moduleBg: '#4f46e5' };
      }
      if (path.startsWith('/vendas')) {
        return { moduleName: 'Vendas', ModuleIcon: TrendingUp, moduleBg: '#0891b2' };
      }
      if (path.startsWith('/financeiro')) {
        return { moduleName: 'Financeiro', ModuleIcon: Wallet, moduleBg: '#059669' };
      }
      if (path.startsWith('/estoque')) {
        return { moduleName: 'Estoque', ModuleIcon: Package, moduleBg: '#7c3aed' };
      }
      if (path.startsWith('/mercado')) {
        return { moduleName: 'Mercado', ModuleIcon: BarChart3, moduleBg: '#b45309' };
      }
      if (path.startsWith('/admin')) {
        return { moduleName: 'Admin', ModuleIcon: Settings, moduleBg: '#475569' };
      }
      if (path.startsWith('/relatorios')) {
        return { moduleName: 'Relatórios', ModuleIcon: FileText, moduleBg: '#374151' };
      }
      return { moduleName: 'Bovinocultura', ModuleIcon: Activity, moduleBg: 'hsl(var(--brand))' };
    }, [location.pathname]);

    // quem vive no curral já encontra as tarefas à vista
    const deCampo = ehPerfilDeCampo(can);
    const [abriuCampo, setAbriuCampo] = useState(false);
    if (deCampo && !abriuCampo) {
      setAbriuCampo(true);
      setOpenMenus((prev) => (prev.includes('Campo') ? prev : [...prev, 'Campo']));
    }

    const toggleMenu = useCallback((title: string) => {
      setOpenMenus((prev) =>
        prev.includes(title) ? prev.filter((t) => t !== title) : [...prev, title]
      );
    }, []);

    return (
      <aside
        id="app-sidebar"
        className={`sidebar ${isCollapsed ? 'collapsed' : ''} ${isMobileOpen ? 'mobile-open' : ''}`}
        aria-hidden={isMobile && !isMobileOpen ? true : undefined}
      >
        <div className="sidebar-header">
          <div className="logo-container">
            {settings.logo_base64 ? (
              <div className="logo-icon" style={{ background: 'transparent', padding: 0 }}>
                <img
                  src={settings.logo_base64}
                  alt="Logo"
                  style={{ width: '100%', height: '100%', objectFit: 'contain' }}
                />
              </div>
            ) : (
              <div className="logo-icon" style={{ background: moduleBg }}>
                <ModuleIcon size={24} color="white" />
              </div>
            )}
            <span className="system-name">{baseSystemName}</span>
          </div>
          {onToggleCollapse && (
            <button className="sidebar-collapse-btn" onClick={onToggleCollapse}>
              {isCollapsed ? <ChevronRight size={18} /> : <ChevronLeft size={18} />}
            </button>
          )}
          {onCloseMobile && (
            <button
              type="button"
              className="sidebar-close-btn"
              onClick={onCloseMobile}
              aria-label="Fechar menu de navegação"
            >
              <X size={20} />
            </button>
          )}
        </div>

        <div className="sidebar-fazenda">
          <div className="farm-selector-wrapper">
            <button
              className={`tenant-badge ${isFarmSelectorOpen ? 'active' : ''} ${isGlobalMode ? 'global' : ''}`}
              onClick={() => setIsFarmSelectorOpen(!isFarmSelectorOpen)}
            >
              {isGlobalMode ? (
                <Globe size={14} style={{ color: '#38bdf8', flexShrink: 0 }} />
              ) : (
                <div className="tenant-dot" />
              )}
              <span
                style={{
                  flex: 1,
                  textAlign: 'left',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                }}
              >
                {isGlobalMode ? 'Todas as fazendas' : activeFarm?.name || 'Escolher fazenda'}
              </span>
              <ChevronDown
                size={14}
                className={`selector-arrow ${isFarmSelectorOpen ? 'up' : ''}`}
              />
            </button>

            <AnimatePresence>
              {isFarmSelectorOpen && (
                <motion.div
                  initial={{ opacity: 0, y: -6 }}
                  animate={{ opacity: 1, y: 0 }}
                  exit={{ opacity: 0, y: -6 }}
                  className="farm-dropdown"
                >
                  <div className="dropdown-header">Fazenda ativa</div>
                  <div className="farm-list">
                    {/* ── Global Mode Option (UX-01: só com a permissão e 2+ fazendas) ── */}
                    {canGlobalView && (
                      <button
                        className={`farm-option global-option ${isGlobalMode ? 'active' : ''}`}
                        onClick={() => {
                          setGlobalMode(true);
                          setIsFarmSelectorOpen(false);
                        }}
                      >
                        <Globe size={14} style={{ flexShrink: 0 }} />
                        <span style={{ flex: 1 }}>Todas as fazendas</span>
                      </button>
                    )}

                    {/* ── Divider ── */}
                    <div
                      style={{
                        height: '1px',
                        background: 'rgba(255,255,255,0.08)',
                        margin: '4px 0',
                      }}
                    />
                    <div
                      style={{
                        fontSize: '9px',
                        fontWeight: 800,
                        color: 'rgba(255,255,255,0.4)',
                        padding: '4px 12px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '6px',
                      }}
                    >
                      <Building2 size={10} /> Uma fazenda
                    </div>

                    {/* ── Individual Farms ── */}
                    {farms.map((farm) => (
                      <button
                        key={farm.id}
                        className={`farm-option ${!isGlobalMode && activeFarm?.id === farm.id ? 'active' : ''}`}
                        onClick={() => {
                          setActiveFarm(farm);
                          setIsFarmSelectorOpen(false);
                        }}
                      >
                        <div className="option-dot" />
                        <span>{farm.name}</span>
                      </button>
                    ))}
                  </div>
                </motion.div>
              )}
            </AnimatePresence>
          </div>
          <PrepararParaCampo />
        </div>

        <nav
          className="sidebar-nav"
          onClick={(e) => {
            // Tocar num link da gaveta fecha-a (inclusive quando o destino é a mesma rota).
            if (onCloseMobile && (e.target as HTMLElement).closest('a')) {
              onCloseMobile();
            }
          }}
        >
          {filteredMenuItems.map((item) => (
            <div key={item.title} className="menu-group">
              {item.subItems ? (
                <>
                  <button
                    className={`menu-button ${openMenus.includes(item.title) ? 'open' : ''}`}
                    onClick={() => toggleMenu(item.title)}
                  >
                    <div className="menu-button-content">
                      <item.icon size={20} className="menu-icon" />
                      <span>{item.rotulo ?? item.title}</span>
                    </div>
                    <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                      {item.title === 'Financeiro & Banco' &&
                        alertPrefs.enabled &&
                        alertPrefs.financeiro &&
                        alerts.financeiro > 0 && <AlertBadge count={alerts.financeiro} />}
                      {item.title === 'Máquina & Frota' &&
                        alertPrefs.enabled &&
                        preventivasVencidas > 0 && <AlertBadge count={preventivasVencidas} />}
                      {item.title === 'Bovinocultura' &&
                        alertPrefs.enabled &&
                        ((alertPrefs.lotes && alerts.lotes > 0) ||
                          (alertPrefs.sanidade && alerts.sanidade > 0)) && (
                          <AlertBadge
                            count={
                              (alertPrefs.lotes ? alerts.lotes : 0) +
                              (alertPrefs.sanidade ? alerts.sanidade : 0)
                            }
                            color="hsl(var(--warning))"
                            textColor="#000"
                          />
                        )}
                      {item.title === 'Administração' &&
                        alertPrefs.enabled &&
                        alertPrefs.configuracoes &&
                        alerts.configuracoes > 0 && <AlertBadge count={alerts.configuracoes} />}
                      {openMenus.includes(item.title) ? (
                        <ChevronDown size={16} />
                      ) : (
                        <ChevronRight size={16} />
                      )}
                    </div>
                  </button>
                  <AnimatePresence>
                    {openMenus.includes(item.title) && (
                      <motion.div
                        initial={{ height: 0, opacity: 0 }}
                        animate={{ height: 'auto', opacity: 1 }}
                        exit={{ height: 0, opacity: 0 }}
                        transition={{ duration: 0.2 }}
                        className="submenu"
                      >
                        {item.subItems.map((sub) => (
                          <Link
                            key={sub.title}
                            to={sub.href}
                            className={`submenu-item ${ehATelaAtual(sub.href, location) ? 'active' : ''}`}
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'space-between',
                            }}
                          >
                            <span>{sub.title}</span>
                            {sub.title === 'Aprovações' && pendingApprovals > 0 && (
                              <AlertBadge count={pendingApprovals} />
                            )}
                            {sub.title === 'Manutenções' &&
                              alertPrefs.enabled &&
                              preventivasVencidas > 0 && <AlertBadge count={preventivasVencidas} />}
                            {sub.title === 'Lotes' &&
                              alertPrefs.enabled &&
                              alertPrefs.lotes &&
                              alerts.lotes > 0 && (
                                <AlertBadge
                                  count={alerts.lotes}
                                  color="hsl(var(--warning))"
                                  textColor="#000"
                                />
                              )}
                            {sub.title === 'Sanidade' &&
                              alertPrefs.enabled &&
                              alertPrefs.sanidade &&
                              alerts.sanidade > 0 && <AlertBadge count={alerts.sanidade} />}
                            {sub.title === 'Contas a Pagar' &&
                              alertPrefs.enabled &&
                              alertPrefs.financeiro &&
                              alerts.financeiroPagar > 0 && (
                                <AlertBadge count={alerts.financeiroPagar} />
                              )}
                            {sub.title === 'Contas a Receber' &&
                              alertPrefs.enabled &&
                              alertPrefs.financeiro &&
                              alerts.financeiroReceber > 0 && (
                                <AlertBadge
                                  count={alerts.financeiroReceber}
                                  color="#f59e0b"
                                  textColor="#000"
                                />
                              )}
                            {sub.title === 'Assinatura & Planos' &&
                              alertPrefs.enabled &&
                              alertPrefs.configuracoes &&
                              alerts.configuracoes > 0 && (
                                <AlertBadge count={alerts.configuracoes} />
                              )}
                          </Link>
                        ))}
                      </motion.div>
                    )}
                  </AnimatePresence>
                </>
              ) : (
                <Link
                  to={item.href || '#'}
                  className={`menu-button standalone ${location.pathname === item.href ? 'active' : ''}`}
                >
                  <div className="menu-button-content">
                    <item.icon size={20} className="menu-icon" />
                    <span>{item.rotulo ?? item.title}</span>
                  </div>
                  {item.title === 'Aprovações' && pendingApprovals > 0 && (
                    <AlertBadge count={pendingApprovals} />
                  )}
                </Link>
              )}
            </div>
          ))}
        </nav>

        {isMobile && (
          <button
            type="button"
            className="sidebar-ajuda"
            onClick={() => {
              onCloseMobile?.();
              window.dispatchEvent(new CustomEvent('abrir-ajuda'));
            }}
          >
            <HelpCircle size={18} /> Ajuda e suporte
          </button>
        )}
      </aside>
    );
  }
);

Sidebar.displayName = 'Sidebar';
