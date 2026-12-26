import React, { useState, useEffect, useMemo, useCallback } from 'react';
import { filtrarMenuPorAcesso, planoInclui } from '../../utils/menuAcesso';
import { destinoDoCampo, LINHAS_DO_CAMPO } from '../../constants/tarefasDoCampo';
import {
  Home,
  Beef,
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
import { useDepoisDaTela } from '../../lib/depoisDaTela';
import { useSidebarAlerts } from '../../hooks/useSidebarAlerts';
import { useFrotaAlerts } from '../../hooks/useFrotaAlerts';
import { usePermissions } from '../../hooks/usePermissions';
import { useCriacao } from '../../hooks/useCriacao';
import { harasContratado } from '../../utils/haras';
import { IconeHaras } from './IconeHaras';
import { useSystemSettings } from '../../contexts/SystemSettingsContext';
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
  /** Módulo pago à parte: não aparece nem em plano sem restrição. */
  soContratado?: boolean;
  subItems?: SubItem[];
  /** Uma linha só no menu: as telas dele ficam na tela de início, e aqui servem à busca e ao acesso. */
  linhaUnica?: boolean;
}

export const menuItems: NavItem[] = [
  { title: 'Dashboard', rotulo: 'Início', icon: Home, href: '/painel' },
  {
    // a rotina de quem está no curral: as tarefas ficam na tela do Campo, cada uma com o plano dela
    title: 'Campo',
    icon: Beef,
    linhaUnica: true,
    subItems: LINHAS_DO_CAMPO,
  },
  { title: 'Aprovações', icon: ClipboardCheck, href: '/aprovacoes', soAprovador: true },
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
  {
    title: 'Bovinocultura',
    rotulo: 'Rebanho',
    icon: Activity,
    permission: 'bovinocultura',
    subItems: [
      {
        // visão geral, evolução e indicadores: basta poder ver uma das abas
        title: 'Painel',
        href: '/rebanho/dashboard',
        anyOf: ['bovinocultura_dashboard', 'bovinocultura_animais'],
        plano: 'Bovinocultura:Painel do rebanho',
      },
      { title: 'Animais', href: '/rebanho/animal', permission: 'bovinocultura_animais' },
      { title: 'Lotes', href: '/rebanho/lote', permission: 'bovinocultura_lotes' },
      { title: 'Pastos', href: '/rebanho/pasto', permission: 'bovinocultura_pastos' },
      {
        title: 'Pesagens & GMD',
        href: '/rebanho/pesagem',
        permission: 'bovinocultura_pesagem',
      },
      { title: 'Nutrição', href: '/rebanho/nutricao', permission: 'bovinocultura_nutricao' },
      { title: 'Sanidade', href: '/rebanho/sanidade', permission: 'bovinocultura_sanidade' },
      {
        title: 'Reprodução',
        href: '/rebanho/reproducao',
        permission: 'bovinocultura_reproducao',
      },
      {
        title: 'Confinamento',
        href: '/rebanho/confinamento',
        permission: 'bovinocultura_confinamento',
      },
      {
        title: 'Compras & Entrada',
        href: '/rebanho/compras',
        permission: 'bovinocultura_compras',
      },
      {
        title: 'Embarques & Romaneios',
        href: '/rebanho/romaneios',
        permission: 'bovinocultura_romaneios',
      },
    ],
  },
  {
    title: 'Haras',
    icon: IconeHaras,
    permission: 'haras',
    soContratado: true,
    subItems: [
      {
        title: 'Painel',
        href: '/haras/painel',
        anyOf: ['bovinocultura_reproducao', 'bovinocultura_animais'],
      },
      { title: 'Plantel', href: '/haras/plantel', permission: 'bovinocultura_animais' },
      { title: 'Reprodução', href: '/haras/reproducao', permission: 'bovinocultura_reproducao' },
      { title: 'Potros', href: '/haras/potros', permission: 'bovinocultura_animais' },
      { title: 'Saúde', href: '/haras/saude', permission: 'bovinocultura_sanidade' },
      { title: 'Registros', href: '/haras/registros', permission: 'bovinocultura_animais' },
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
  { title: 'Relatórios', icon: FileText, href: '/relatorios' },
];

/** Maps URL prefix → sidebar module title */
const routeToModule: Record<string, string> = {
  '/admin': 'Administração',
  '/rebanho': 'Bovinocultura',
  '/haras': 'Haras',
  '/frota': 'Máquina & Frota',
  '/compras': 'Compra & Cotação',
  '/vendas': 'Venda & CRM',
  '/estoque': 'Estoque',
  '/financeiro': 'Financeiro & Banco',
};

/** Returns the module title that matches the current pathname, or empty string */
const getModuleFromPath = (pathname: string): string => {
  if (/^\/(rebanho|frota)\/campo/.test(pathname)) {
    return 'Campo';
  }
  const match = Object.entries(routeToModule).find(([prefix]) => pathname.startsWith(prefix));
  return match ? match[1] : '';
};

/** Endereço de um item sem lista aberta: o do próprio item ou, no Campo, a primeira tela que a pessoa usa. */
const destinoDaLinha = (item: NavItem): string =>
  item.linhaUnica ? destinoDoCampo(item.subItems ?? []) : item.href || '#';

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

    const depoisDaTela = useDepoisDaTela();
    const { alerts } = useSidebarAlerts();
    const { preventivasVencidas } = useFrotaAlerts(planoInclui(tenant, 'Frota') && depoisDaTela);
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
      if (!activeTenantId || !depoisDaTela) {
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
    }, [activeTenantId, depoisDaTela]);

    // Helper para checar permissão (agora utiliza a Matriz de CRUD)
    const { can } = usePermissions();
    const { especieId } = useCriacao(harasContratado(tenant) ? 'equino' : undefined);

    // Dynamically compute the menu items the user has access to
    const filteredMenuItems = useMemo(
      () => filtrarMenuPorAcesso(menuItems, { can, tenant, especieId }),
      [tenant, can, especieId]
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
      return { moduleName: 'Rebanho', ModuleIcon: Activity, moduleBg: 'hsl(var(--brand))' };
    }, [location.pathname]);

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
              {item.subItems && !item.linhaUnica ? (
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
                  to={destinoDaLinha(item)}
                  className={`menu-button standalone ${location.pathname === destinoDaLinha(item).split('?')[0] ? 'active' : ''}`}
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
                  initial={{ opacity: 0, y: 6 }}
                  animate={{ opacity: 1, y: 0 }}
                  exit={{ opacity: 0, y: 6 }}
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
        </div>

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
