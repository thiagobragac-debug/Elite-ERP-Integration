import React, { useEffect } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { Beef, CloudUpload, Home, LayoutGrid, Menu, Moon, Sun } from 'lucide-react';
import { useTheme } from '../../contexts/ThemeContext';
import { destinoDoCampo } from '../../constants/tarefasDoCampo';
import { usePermissions } from '../../hooks/usePermissions';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { useMediaQuery } from '../../hooks/useMediaQuery';
import { APARELHO_DE_MAO, guardarEntrada } from '../../lib/entradaDoAparelho';
import { ehPerfilDeCampo } from '../../utils/menuAcesso';
import { usePendenciasDeEnvio } from '../OfflineSync/pendenciasContexto';
import './BarraInferior.css';

/**
 * Barra fixa do celular (UX-04): o que se usa todo dia fica ao alcance do polegar. Com `soCampo`, o Campo
 * ocupa o aparelho inteiro e a barra é a única saída para o resto do sistema.
 */
export const BarraInferior: React.FC<{
  onAbrirMenu: () => void;
  menuAberto: boolean;
  soCampo?: boolean;
}> = ({ onAbrirMenu, menuAberto, soCampo = false }) => {
  const { pathname } = useLocation();
  const { can } = usePermissions();
  const { itens, recusados, aberta, setAberta } = usePendenciasDeEnvio();
  const tarefas = useTarefasDoCampo();
  const { theme, toggleTheme } = useTheme();

  // no computador o menu volta e a pessoa continua no Campo, de onde saiu; no celular e no tablet o Campo
  // sempre ocupa a tela, então a saída é outra tela
  const deMao = useMediaQuery(APARELHO_DE_MAO);
  let saida = destinoDoCampo(tarefas);
  if (deMao) {
    saida = ehPerfilDeCampo(can) ? '/rebanho/animal' : '/painel';
  }

  // a página e os avisos deixam o lugar da barra (BarraInferior.css)
  useEffect(() => {
    document.body.classList.add('com-barra');
    return () => document.body.classList.remove('com-barra');
  }, []);

  const noCampo = /^\/(rebanho|frota)\/campo/.test(pathname);

  return (
    <nav className="barra-inferior" data-so-campo={soCampo || undefined} aria-label="Atalhos">
      {/* quem só lança no curral abre o sistema no Campo: o painel não é o começo do dia dele */}
      {!soCampo && !ehPerfilDeCampo(can) && (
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
      {soCampo ? (
        <>
          <button type="button" onClick={toggleTheme}>
            {theme === 'light' ? <Moon size={20} /> : <Sun size={20} />}
            {theme === 'light' ? 'Tela escura' : 'Tela clara'}
          </button>
          <Link to={saida} onClick={() => guardarEntrada('completo')}>
            <LayoutGrid size={20} />
            Sistema completo
          </Link>
        </>
      ) : (
        <button
          type="button"
          onClick={onAbrirMenu}
          aria-expanded={menuAberto}
          aria-controls="app-sidebar"
        >
          <Menu size={20} />
          Menu
        </button>
      )}
    </nav>
  );
};
