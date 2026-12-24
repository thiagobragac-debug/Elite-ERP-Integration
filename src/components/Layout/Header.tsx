import React from 'react';
import { Search, HelpCircle, LogOut, Sun, Moon, User, Maximize2, Menu } from 'lucide-react';
import { useNavigate, useLocation } from 'react-router-dom';
import { useAuth } from '../../contexts/AuthContext';
import { confirmarSaida } from '../../lib/sairDaConta';
import { useTheme } from '../../contexts/ThemeContext';
import { useTenantProfile } from '../../contexts/TenantContext';
import { getRoleLabel } from '../../types/tenant';
import { NotificationCenter } from '../Notifications/NotificationCenter';
import { CepeaBadge } from '../Market/CepeaBadge';
import { AjudaPanel } from '../Ajuda/AjudaPanel';
import './Header.css';

interface HeaderProps {
  onOpenProfile?: () => void;
  onToggleKiosk?: () => void;
  onOpenCommandPalette?: () => void;
  /** Abre a gaveta de navegação (só aparece em telas < 768px, via CSS). */
  onOpenMobileMenu?: () => void;
  isMobileMenuOpen?: boolean;
}

export const Header: React.FC<HeaderProps> = ({
  onOpenProfile = () => {},
  onToggleKiosk,
  onOpenCommandPalette,
  onOpenMobileMenu,
  isMobileMenuOpen = false,
}) => {
  const { user, logout } = useAuth();
  const { theme, toggleTheme } = useTheme();
  const { userProfile } = useTenantProfile();
  const navigate = useNavigate();
  const location = useLocation();
  const [isDropdownOpen, setIsDropdownOpen] = React.useState(false);
  const dropdownRef = React.useRef<HTMLDivElement>(null);

  // Derive user-facing role label from real profile data
  const roleLabel = getRoleLabel(userProfile?.role);

  const [ajudaAberta, setAjudaAberta] = React.useState(false);
  const handleOpenSupport = () => setAjudaAberta(true);

  // no celular a Ajuda abre pela gaveta do menu
  React.useEffect(() => {
    const abrir = () => setAjudaAberta(true);
    window.addEventListener('abrir-ajuda', abrir);
    return () => window.removeEventListener('abrir-ajuda', abrir);
  }, []);

  React.useEffect(() => {
    function handleClickOutside(event: MouseEvent) {
      if (dropdownRef.current && !dropdownRef.current.contains(event.target as Node)) {
        setIsDropdownOpen(false);
      }
    }
    document.addEventListener('mousedown', handleClickOutside);
    return () => {
      document.removeEventListener('mousedown', handleClickOutside);
    };
  }, []);

  const isFleetRoute = location.pathname.startsWith('/frota');

  return (
    <header className="header">
      {onOpenMobileMenu && (
        <button
          type="button"
          className="action-btn header-menu-btn"
          onClick={onOpenMobileMenu}
          aria-label="Abrir menu de navegação"
          aria-expanded={isMobileMenuOpen}
          aria-controls="app-sidebar"
        >
          <Menu size={20} />
        </button>
      )}
      <div
        className="header-search"
        onClick={onOpenCommandPalette}
        title="Pesquisar (Ctrl+K)"
        style={{ cursor: 'pointer' }}
      >
        <Search size={20} className="search-icon" />
        <input
          type="text"
          placeholder={
            isFleetRoute
              ? 'Pesquisar máquinas, OS, abastecimentos...'
              : 'Pesquisar animais, lotes, notas...'
          }
          readOnly
          onFocus={(e) => {
            e.target.blur();
            onOpenCommandPalette?.();
          }}
          style={{ cursor: 'pointer' }}
        />
      </div>

      <CepeaBadge />

      <div className="header-actions">
        <button
          className="action-btn"
          onClick={toggleTheme}
          title={theme === 'light' ? 'Mudar para modo escuro' : 'Mudar para modo claro'}
        >
          {theme === 'light' ? <Moon size={20} /> : <Sun size={20} />}
        </button>

        {onToggleKiosk && (
          <button className="action-btn" onClick={onToggleKiosk} title="Ativar Modo Kiosk (Alt+F)">
            <Maximize2 size={20} />
          </button>
        )}

        <NotificationCenter />

        <button className="action-btn" onClick={handleOpenSupport} title="Ajuda e suporte">
          <HelpCircle size={20} />
        </button>

        <AjudaPanel aberto={ajudaAberta} onFechar={() => setAjudaAberta(false)} />

        <div className="user-profile-wrapper" ref={dropdownRef}>
          <div
            className="user-profile"
            onClick={() => setIsDropdownOpen(!isDropdownOpen)}
            style={{ cursor: 'pointer' }}
          >
            <div className="user-info">
              <span className="user-name">{user?.name || 'Usuário'}</span>
              <span className="user-role">{roleLabel}</span>
            </div>
            <div className="user-avatar-container">
              {user?.avatar ? (
                <img
                  src={user.avatar}
                  alt={user.name}
                  className="user-avatar"
                  onError={(e) => {
                    (e.target as HTMLImageElement).style.display = 'none';
                    (e.target as HTMLImageElement).parentElement?.classList.add('show-initials');
                  }}
                />
              ) : null}
              <div className="user-initials">
                {(user?.name || 'U')
                  .split(' ')
                  .map((n) => n[0])
                  .join('')
                  .slice(0, 2)
                  .toUpperCase()}
              </div>
            </div>
          </div>

          <div className={`user-dropdown ${isDropdownOpen ? 'open' : ''}`}>
            <button
              className="dropdown-item"
              onClick={() => {
                setIsDropdownOpen(false);
                navigate('/admin/perfil');
              }}
            >
              <User size={16} />
              <span>Meu Perfil</span>
            </button>
            <button
              className="dropdown-item logout"
              onClick={() => {
                setIsDropdownOpen(false);
                void confirmarSaida().then((sair) => {
                  if (sair) {
                    void logout();
                  }
                });
              }}
            >
              <LogOut size={16} />
              <span>Sair do Sistema</span>
            </button>
          </div>
        </div>
      </div>
    </header>
  );
};
