import React from 'react';
import { Link, useLocation } from 'react-router-dom';
import { Beef, CloudUpload, Home, Menu } from 'lucide-react';
import { destinoDoCampo } from '../../constants/tarefasDoCampo';
import { usePermissions } from '../../hooks/usePermissions';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { ehPerfilDeCampo } from '../../utils/menuAcesso';
import { usePendenciasDeEnvio } from '../OfflineSync/pendenciasContexto';
import './BarraInferior.css';

/** Barra fixa do celular (UX-04): o que se usa todo dia fica ao alcance do polegar. */
export const BarraInferior: React.FC<{ onAbrirMenu: () => void; menuAberto: boolean }> = ({
  onAbrirMenu,
  menuAberto,
}) => {
  const { pathname } = useLocation();
  const { can } = usePermissions();
  const { itens, recusados, aberta, setAberta } = usePendenciasDeEnvio();
  const tarefas = useTarefasDoCampo();

  const noCampo = /^\/(rebanho|frota)\/campo/.test(pathname);

  return (
    <nav className="barra-inferior" aria-label="Atalhos">
      {/* quem só lança no curral abre o sistema no Campo: o painel não é o começo do dia dele */}
      {!ehPerfilDeCampo(can) && (
        <Link to="/painel" aria-current={pathname === '/painel' ? 'page' : undefined}>
          <Home size={20} />
          Início
        </Link>
      )}
      {tarefas.length > 0 && (
        <Link to={destinoDoCampo(tarefas)} aria-current={noCampo ? 'page' : undefined}>
          <Beef size={20} />
          Campo
        </Link>
      )}
      <button
        type="button"
        onClick={() => setAberta(!aberta)}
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
  );
};
