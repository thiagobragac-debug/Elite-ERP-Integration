import React, { useEffect, useRef } from 'react';
import { Link, useLocation, useNavigate } from 'react-router-dom';
import { useConfirm } from '../../contexts/ConfirmContext';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { ICONES_DAS_TAREFAS } from './iconesDasTarefas';
import './campo.css';

/** Tablet deitado: as tarefas ficam ao lado da que está aberta, para trocar sem voltar ao início. */
export const TarefasAoLado: React.FC = () => {
  const { pathname, search, key } = useLocation();
  const navigate = useNavigate();
  const { confirm } = useConfirm();
  const tarefas = useTarefasDoCampo();
  const digitados = useRef(new Set<HTMLInputElement | HTMLTextAreaElement>());

  // o que a pessoa digitou nesta tarefa; depois de salvar, o próprio formulário esvazia os campos
  useEffect(() => {
    const campos = digitados.current;
    campos.clear();
    const anotar = (e: Event) => {
      const campo = e.target;
      if (
        (campo instanceof HTMLInputElement || campo instanceof HTMLTextAreaElement) &&
        campo.closest('.campo') &&
        campo.inputMode !== 'search'
      ) {
        campos.add(campo);
      }
    };
    document.addEventListener('input', anotar, true);
    return () => document.removeEventListener('input', anotar, true);
  }, [key]);

  const faltaSalvar = () =>
    new URLSearchParams(search).has('etapa') ||
    !!document.querySelector('.campo-animais [aria-pressed="true"]') ||
    [...digitados.current].some((c) => c.isConnected && c.value.trim() !== '');

  const trocar = async (href: string) => {
    if (
      faltaSalvar() &&
      !(await confirm({
        title: 'Trocar de tarefa?',
        description: 'O que você preencheu aqui ainda não foi registrado e será perdido.',
        confirmText: 'Trocar',
        cancelText: 'Continuar aqui',
        variant: 'warning',
      }))
    ) {
      return;
    }
    navigate(href);
  };

  const aberta = new URLSearchParams(search).get('tarefa');
  const ehAberta = (href: string) => href.startsWith(pathname) && href.endsWith(`tarefa=${aberta}`);

  return (
    <nav className="campo-ao-lado" aria-label="Tarefas do Campo">
      {tarefas.map((t) => {
        const Icone = ICONES_DAS_TAREFAS[t.id];
        return (
          <Link
            key={t.id}
            to={t.href}
            aria-current={ehAberta(t.href) ? 'page' : undefined}
            onClick={(e) => {
              e.preventDefault();
              void trocar(t.href);
            }}
          >
            <Icone size={24} />
            {t.title}
          </Link>
        );
      })}
    </nav>
  );
};
