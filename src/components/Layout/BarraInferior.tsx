import React, { useEffect, useMemo, useState } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { Beef, CloudUpload, Home, Menu, Plus, X } from 'lucide-react';
import { menuItems } from '../Sidebar/Sidebar';
import { filtrarMenuPorAcesso } from '../../utils/menuAcesso';
import { usePermissions } from '../../hooks/usePermissions';
import { useTenantCore } from '../../contexts/TenantContext';
import { usePendenciasDeEnvio } from '../OfflineSync/pendenciasContexto';
import './BarraInferior.css';

/** Barra fixa do celular (UX-04): o que se usa todo dia fica ao alcance do polegar. */
export const BarraInferior: React.FC<{ onAbrirMenu: () => void; menuAberto: boolean }> = ({
  onAbrirMenu,
  menuAberto,
}) => {
  const { pathname, key } = useLocation();
  const { tenant } = useTenantCore();
  const { can } = usePermissions();
  const { itens, recusados, aberta, setAberta } = usePendenciasDeEnvio();
  // guarda a visita em que foi aberta: ao navegar, fecha sozinha
  const [lancarEm, setLancarEm] = useState<string | null>(null);
  const lancando = lancarEm === key;

  const campo = useMemo(
    () => filtrarMenuPorAcesso(menuItems, { can, tenant }).find((i) => i.title === 'Campo'),
    [can, tenant]
  );
  const tarefas = campo?.subItems?.filter((s) => s.href.includes('?')) ?? [];
  const temModoCampo = campo?.subItems?.some((s) => s.href === '/bovinocultura/campo');

  useEffect(() => {
    if (!lancando) {
      return;
    }
    const aoTeclar = (e: KeyboardEvent) => e.key === 'Escape' && setLancarEm(null);
    window.addEventListener('keydown', aoTeclar);
    return () => window.removeEventListener('keydown', aoTeclar);
  }, [lancando]);

  const atual = (href: string) => (pathname === href ? 'page' : undefined);

  return (
    <>
      {lancando && (
        <>
          <div className="lancar-fundo" onClick={() => setLancarEm(null)} aria-hidden="true" />
          <div role="dialog" aria-label="O que você quer lançar?" className="lancar-folha">
            <div>
              <strong>O que você quer lançar?</strong>
              <button type="button" onClick={() => setLancarEm(null)} aria-label="Fechar">
                <X size={20} />
              </button>
            </div>
            <ul>
              {tarefas.map((t) => (
                <li key={t.href}>
                  <Link to={t.href}>{t.title}</Link>
                </li>
              ))}
            </ul>
          </div>
        </>
      )}
      <nav className="barra-inferior" aria-label="Atalhos">
        <Link to="/painel" aria-current={atual('/painel')}>
          <Home size={20} />
          Início
        </Link>
        {temModoCampo && (
          <Link to="/bovinocultura/campo" aria-current={atual('/bovinocultura/campo')}>
            <Beef size={20} />
            Campo
          </Link>
        )}
        {tarefas.length > 0 && (
          <button
            type="button"
            onClick={() => {
              setAberta(false);
              setLancarEm(lancando ? null : key);
            }}
            aria-expanded={lancando}
          >
            <Plus size={22} />
            Lançar
          </button>
        )}
        <button
          type="button"
          onClick={() => {
            setLancarEm(null);
            setAberta(!aberta);
          }}
          aria-expanded={aberta}
          aria-label={
            itens.length > 0 ? `Pendências de envio: ${itens.length}` : 'Pendências de envio'
          }
        >
          <CloudUpload size={20} />
          Pendências
          {itens.length > 0 && (
            <span className="barra-inferior-conta" data-recusado={recusados > 0 || undefined}>
              {itens.length}
            </span>
          )}
        </button>
        <button
          type="button"
          onClick={onAbrirMenu}
          aria-expanded={menuAberto}
          aria-controls="app-sidebar"
        >
          <Menu size={20} />
          Menu
        </button>
      </nav>
    </>
  );
};
