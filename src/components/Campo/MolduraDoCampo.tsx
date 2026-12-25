import React, { useEffect } from 'react';
import { ArrowLeft, WifiOff } from 'lucide-react';
import { usePendenciasDeEnvio } from '../OfflineSync/pendenciasContexto';
import './campo.css';

/** Alto da tarefa: volta para a lista, diz onde a pessoa está e, sem sinal, avisa ali mesmo. */
export const CabecalhoDaTarefa: React.FC<{
  titulo: string;
  onVoltar: () => void;
  children?: React.ReactNode;
}> = ({ titulo, onVoltar, children }) => {
  const { semSinal, aguardando, recusados, setAberta } = usePendenciasDeEnvio();
  const guardados = aguardando + recusados;
  return (
    <header className="campo-topo">
      <button type="button" className="campo-voltar" onClick={onVoltar} aria-label="Voltar">
        <ArrowLeft size={22} />
      </button>
      <div>
        <h1>{titulo}</h1>
        {children && <p>{children}</p>}
      </div>
      {(semSinal || guardados > 0) && (
        <button
          type="button"
          className="campo-sinal"
          data-recusado={recusados > 0 || undefined}
          onClick={() => setAberta(true)}
        >
          {semSinal && <WifiOff size={15} />}
          <span role="status">
            {recusados > 0
              ? `${recusados} ${recusados === 1 ? 'recusado' : 'recusados'}`
              : guardados > 0
                ? `${guardados} ${guardados === 1 ? 'guardado' : 'guardados'}`
                : 'Sem sinal'}
          </span>
        </button>
      )}
    </header>
  );
};

/** O teclado do celular cobre o pé da tela: mede o quanto ele ocupa para o botão subir junto. */
function useAlturaDoTeclado() {
  useEffect(() => {
    const visivel = window.visualViewport;
    if (!visivel) {
      return;
    }
    const raiz = document.documentElement;
    const medir = () => {
      // com a tela ampliada pelos dedos a parte visível também encolhe, e isso não é teclado
      const coberto =
        visivel.scale > 1.05 ? 0 : window.innerHeight - visivel.height - visivel.offsetTop;
      raiz.style.setProperty('--campo-teclado', `${coberto > 80 ? Math.round(coberto) : 0}px`);
    };
    medir();
    visivel.addEventListener('resize', medir);
    visivel.addEventListener('scroll', medir);
    return () => {
      visivel.removeEventListener('resize', medir);
      visivel.removeEventListener('scroll', medir);
      raiz.style.removeProperty('--campo-teclado');
    };
  }, []);
}

/** Pé da tarefa: o botão principal fica sempre no mesmo lugar, ao alcance do polegar. */
export const PeDoCampo: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  useAlturaDoTeclado();
  useEffect(() => {
    // no celular o pé ocupa o lugar da barra de atalhos (campo.css)
    document.body.classList.add('campo-com-pe');
    return () => document.body.classList.remove('campo-com-pe');
  }, []);
  return (
    <div className="campo-pe">
      <div>{children}</div>
    </div>
  );
};
