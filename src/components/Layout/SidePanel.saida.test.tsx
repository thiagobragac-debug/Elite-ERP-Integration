import '@testing-library/jest-dom';
import { useState } from 'react';
import { act, fireEvent, render, screen } from '@testing-library/react';
import { Home } from 'lucide-react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { SidePanel } from './SidePanel';
import { SearchableSelect } from '../Forms/SearchableSelect';
import { DateInput } from '../Form/DateInput';
import { useFormDraft } from '../../hooks/useFormDraft';
import { definirDonoDosRascunhos } from '../../lib/rascunhos';

vi.mock('react-hot-toast', () => {
  const t: any = vi.fn();
  t.error = vi.fn();
  t.success = vi.fn();
  t.dismiss = vi.fn();
  return { default: t };
});
import toast from 'react-hot-toast';

const onClose = vi.fn();
const onCancel = vi.fn();
const onSubmit = vi.fn();
const esc = () => fireEvent.keyDown(document.body, { key: 'Escape' });
const pergunta = () => screen.queryByRole('alertdialog', { name: 'Sair sem salvar?' });

const Painel = ({ children, ...p }: any) => (
  <SidePanel isOpen title="Painel" icon={Home} {...{ onClose, onCancel, onSubmit }} {...p}>
    {children ?? <input aria-label="nome" />}
  </SidePanel>
);
const digitar = () => fireEvent.input(screen.getByLabelText('nome'), { target: { value: 'x' } });

describe('SidePanel: sair com algo digitado', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    definirDonoDosRascunhos({ usuario: 'u1', fazenda: 'f1' });
  });

  it('Cancelar de rodapé próprio também pergunta (pesagem em massa apagava tudo)', () => {
    render(
      <Painel
        dirty
        customFooter={
          <button type="button" data-sair-do-painel="">
            Cancelar
          </button>
        }
      />
    );
    fireEvent.click(screen.getByText('Cancelar'));
    expect(pergunta()).toBeInTheDocument();
    expect(onClose).not.toHaveBeenCalled();
  });

  it.each([
    ['Esc', esc],
    ['X', () => fireEvent.click(screen.getByLabelText('Fechar'))],
    ['clique fora', () => fireEvent.mouseDown(document.querySelector('.tauze-sidepanel-overlay')!)],
  ])('%s pergunta antes de fechar', (_n, sair) => {
    render(<Painel />);
    digitar();
    sair();
    expect(pergunta()).toBeInTheDocument();
    expect(onClose).not.toHaveBeenCalled();
    expect(onCancel).not.toHaveBeenCalled();
    fireEvent.click(screen.getByText('Continuar editando'));
    expect(pergunta()).not.toBeInTheDocument();
    expect(onClose).not.toHaveBeenCalled();
  });

  it('sem digitar, Esc fecha sem apagar rascunho (não chama onCancel)', () => {
    render(<Painel />);
    esc();
    expect(onClose).toHaveBeenCalledTimes(1);
    expect(onCancel).not.toHaveBeenCalled();
  });

  it('digitar numa busca ou abrir só para leitura não gera pergunta', () => {
    const { unmount } = render(
      <Painel>
        <input aria-label="nome" placeholder="Buscar animal" />
      </Painel>
    );
    digitar();
    esc();
    expect(pergunta()).not.toBeInTheDocument();
    unmount();
    render(<Painel hideSubmit />);
    digitar();
    esc();
    expect(pergunta()).not.toBeInTheDocument();
  });

  it('escolher numa lista com o mouse também conta como alteração', () => {
    render(
      <Painel>
        <SearchableSelect value="" onChange={vi.fn()} options={[{ value: '1', label: 'Um' }]} />
      </Painel>
    );
    fireEvent.click(screen.getByRole('combobox'));
    fireEvent.click(screen.getByText('Um'));
    esc();
    expect(pergunta()).toBeInTheDocument();
  });

  it('com a lista aberta, Esc fecha só a lista', () => {
    render(
      <Painel>
        <SearchableSelect value="" onChange={vi.fn()} options={[{ value: '1', label: 'Um' }]} />
      </Painel>
    );
    const campo = screen.getByRole('combobox');
    fireEvent.click(campo);
    fireEvent.keyDown(campo, { key: 'Escape' });
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument();
    expect(onClose).not.toHaveBeenCalled();
    fireEvent.keyDown(campo, { key: 'Escape' });
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it('com dois painéis abertos, Esc fecha só o de cima', () => {
    const cima = vi.fn();
    render(
      <>
        <Painel />
        <Painel title="De cima" onClose={cima} />
      </>
    );
    esc();
    expect(cima).toHaveBeenCalledTimes(1);
    expect(onClose).not.toHaveBeenCalled();
  });

  const ComRascunho = ({ edicao = false }) => {
    const [aberto, setAberto] = useState(true);
    const { formData, setFormData } = useFormDraft({
      key: 't',
      initialState: { nome: '' },
      isOpen: aberto,
      isEditMode: edicao,
    });
    return (
      <Painel isOpen={aberto} onClose={() => setAberto(false)} onCancel={undefined}>
        <input
          aria-label="nome"
          value={formData.nome}
          onChange={(e) => setFormData({ nome: e.target.value })}
        />
      </Painel>
    );
  };

  it('"Sair e guardar rascunho" grava na hora, sem esperar o salvamento automático', () => {
    render(<ComRascunho />);
    digitar();
    esc();
    fireEvent.click(screen.getByText('Sair e guardar rascunho'));
    expect(screen.queryByText('Painel')).not.toBeInTheDocument();
    expect(JSON.parse(localStorage.getItem('tauze_draft_t|u1|f1')!).data).toEqual({ nome: 'x' });
  });

  it('"Descartar" apaga o rascunho', () => {
    render(<ComRascunho />);
    digitar();
    esc();
    fireEvent.click(screen.getByText('Descartar'));
    expect(localStorage.getItem('tauze_draft_t|u1|f1')).toBeNull();
  });

  const guardar = (chave: string, nome: string, diasAtras = 0) =>
    localStorage.setItem(
      chave,
      JSON.stringify({
        data: { nome },
        savedAt: new Date(Date.now() - diasAtras * 86_400_000).toISOString(),
      })
    );

  it('com rascunho guardado o formulário abre limpo e pergunta; "Continuar" traz o que foi digitado', () => {
    guardar('tauze_draft_t|u1|f1', 'Lote 7');
    render(<ComRascunho />);
    expect(screen.getByLabelText('nome')).toHaveValue('');
    expect(screen.getByRole('region', { name: 'Rascunho encontrado' })).toBeInTheDocument();
    fireEvent.click(screen.getByText('Continuar de onde parei'));
    expect(screen.getByLabelText('nome')).toHaveValue('Lote 7');
    expect(screen.queryByRole('region', { name: 'Rascunho encontrado' })).not.toBeInTheDocument();
  });

  it('"Começar do zero" apaga o rascunho e deixa o formulário limpo', () => {
    guardar('tauze_draft_t|u1|f1', 'Lote 7');
    render(<ComRascunho />);
    fireEvent.click(screen.getByText('Começar do zero'));
    expect(screen.getByLabelText('nome')).toHaveValue('');
    expect(localStorage.getItem('tauze_draft_t|u1|f1')).toBeNull();
  });

  it.each([
    ['de outra fazenda', 'tauze_draft_t|u1|f2', 0],
    ['de outra pessoa', 'tauze_draft_t|u2|f1', 0],
    ['de mais de 7 dias', 'tauze_draft_t|u1|f1', 8],
  ])('não oferece rascunho %s', (_n, chave, dias) => {
    guardar(chave, 'x', dias);
    render(<ComRascunho />);
    expect(screen.queryByRole('region', { name: 'Rascunho encontrado' })).not.toBeInTheDocument();
  });

  it('na edição não promete rascunho', () => {
    render(<ComRascunho edicao />);
    digitar();
    esc();
    expect(screen.queryByText('Sair e guardar rascunho')).not.toBeInTheDocument();
    expect(screen.getByText('Sair e perder o que digitei')).toBeInTheDocument();
  });

  it('não envia com data inexistente na tela', async () => {
    render(
      <Painel>
        <DateInput aria-label="data" value="" onChange={vi.fn()} />
      </Painel>
    );
    const c = screen.getByLabelText('data');
    fireEvent.change(c, { target: { value: '31/02/2026' } });
    fireEvent.blur(c);
    fireEvent.click(screen.getByText('Salvar Alterações'));
    expect(onSubmit).not.toHaveBeenCalled();
    expect(toast.error).toHaveBeenCalled();
  });

  it('o mesmo erro numa segunda tentativa avisa de novo', async () => {
    render(<Painel erro="Falta o peso" />);
    expect(toast.error).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByText('Salvar Alterações'));
    await act(
      () =>
        new Promise((r) => {
          setTimeout(r, 5);
        })
    );
    expect(toast.error).toHaveBeenCalledTimes(2);
  });
});
