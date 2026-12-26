import React, { useRef, useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { Download, FileText, ImagePlus, Star, Trash2, Upload } from 'lucide-react';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { SidePanel } from '../../components/Layout/SidePanel';
import { useConfirm } from '../../contexts/ConfirmContext';
import { useTenantFarm } from '../../contexts/TenantContext';
import { formatDateBR } from '../../utils/date';
import { EscolhaDaEgua } from './CamposDosPaineis';
import { abrirArquivo, enviarArquivo, excluirArquivo, usarComoPrincipal } from './gravarArquivos';
import {
  CHAVE_DOS_DOCUMENTOS,
  CHAVE_DOS_REGISTROS,
  chaveDosArquivos,
  NOME_DO_ARQUIVO,
  useArquivosDoCavalo,
  type ArquivoDoCavalo,
  type TipoDeArquivo,
} from './useFichaDoCavalo';

const FOTOS = 'image/*';
const mensagem = (e: unknown) => (e instanceof Error ? e.message : 'Não foi possível concluir.');

/** Botão que abre a câmera ou a galeria e guarda as fotos na ficha. */
export const BotaoDeFotos: React.FC<{ animalId: string; className?: string; rotulo: string }> = ({
  animalId,
  className = 'glass-btn secondary',
  rotulo,
}) => {
  const { activeTenantId } = useTenantFarm();
  const queryClient = useQueryClient();
  const campo = useRef<HTMLInputElement>(null);
  const [enviando, setEnviando] = useState('');

  const enviar = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const fotos = [...(e.target.files ?? [])];
    e.target.value = '';
    if (fotos.length === 0 || !activeTenantId) {
      return;
    }
    let guardadas = 0;
    try {
      // uma por vez: a primeira vira a principal, e o sinal do campo não aguenta várias juntas
      for (const f of fotos) {
        setEnviando(`Enviando ${guardadas + 1} de ${fotos.length}...`);
        await enviarArquivo(activeTenantId, animalId, f, 'foto');
        guardadas += 1;
      }
      toast.success(guardadas === 1 ? 'Foto guardada.' : `${guardadas} fotos guardadas.`);
    } catch (err) {
      toast.error(
        guardadas > 0
          ? `${mensagem(err)} Guardadas: ${guardadas} de ${fotos.length}.`
          : mensagem(err)
      );
    } finally {
      setEnviando('');
      queryClient.invalidateQueries({ queryKey: chaveDosArquivos(animalId) });
    }
  };

  return (
    <>
      <button
        type="button"
        className={className}
        disabled={!!enviando}
        onClick={() => campo.current?.click()}
      >
        <ImagePlus size={18} /> {enviando || rotulo}
      </button>
      <input
        ref={campo}
        type="file"
        accept={FOTOS}
        multiple
        hidden
        aria-label="Escolher fotos"
        onChange={enviar}
      />
    </>
  );
};

/** Sem `animalId` a pessoa escolhe o animal no próprio painel. */
export const PainelDoDocumento: React.FC<{
  animalId?: string;
  animais?: { id: string; nome: string }[];
  aoFechar: () => void;
}> = ({ animalId, animais = [], aoFechar }) => {
  const { activeTenantId } = useTenantFarm();
  const queryClient = useQueryClient();
  const [tipo, setTipo] = useState<TipoDeArquivo>('registro');
  const [data, setData] = useState('');
  const [arquivo, setArquivo] = useState<File | null>(null);
  const [escolhido, setEscolhido] = useState('');
  const dono = animalId ?? escolhido;
  const [enviando, setEnviando] = useState(false);

  const enviar = async () => {
    if (!arquivo || !dono || !activeTenantId) {
      return;
    }
    setEnviando(true);
    try {
      await enviarArquivo(activeTenantId, dono, arquivo, tipo, data);
      toast.success('Documento guardado.');
      queryClient.invalidateQueries({ queryKey: chaveDosArquivos(dono) });
      queryClient.invalidateQueries({ queryKey: CHAVE_DOS_DOCUMENTOS });
      queryClient.invalidateQueries({ queryKey: CHAVE_DOS_REGISTROS });
      aoFechar();
    } catch (err) {
      toast.error(mensagem(err));
    } finally {
      setEnviando(false);
    }
  };

  return (
    <SidePanel
      isOpen
      size="medium"
      onClose={aoFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void enviar();
      }}
      title="Novo documento"
      subtitle="PDF ou foto do papel, até 10 MB."
      icon={FileText}
      submitLabel="Guardar"
      loading={enviando}
      submitDisabled={!arquivo || !dono}
      submitDisabledHint={dono ? 'Escolha o arquivo.' : 'Escolha o animal.'}
    >
      <section className="tauze-form-section haras-campos">
        {!animalId && (
          <EscolhaDaEgua rotulo="Animal" eguas={animais} valor={escolhido} aoMudar={setEscolhido} />
        )}
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="documento-tipo">
              Tipo
            </label>
            <select
              id="documento-tipo"
              className="tauze-input"
              value={tipo}
              onChange={(e) => setTipo(e.target.value as TipoDeArquivo)}
            >
              {(Object.keys(NOME_DO_ARQUIVO) as TipoDeArquivo[])
                .filter((t) => t !== 'foto')
                .map((t) => (
                  <option key={t} value={t}>
                    {NOME_DO_ARQUIVO[t]}
                  </option>
                ))}
            </select>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="documento-data">
              Data do documento (opcional)
            </label>
            <input
              id="documento-data"
              className="tauze-input"
              type="date"
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="documento-arquivo">
            Arquivo
          </label>
          <input
            id="documento-arquivo"
            className="tauze-input"
            type="file"
            accept=".pdf,.jpg,.jpeg,.png,.webp"
            onChange={(e) => setArquivo(e.target.files?.[0] ?? null)}
          />
        </div>
      </section>
    </SidePanel>
  );
};

export const ArquivosDoCavalo: React.FC<{
  animalId: string;
  podeEditar: boolean;
  busca: string;
}> = ({ animalId, podeEditar, busca }) => {
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();
  const [novo, setNovo] = useState(false);
  const { data: arquivos = [], isLoading, isError, refetch } = useArquivosDoCavalo(animalId);
  if (isError) {
    return <FalhaAoCarregar oQue="os documentos" aoTentar={refetch} />;
  }
  const fotos = arquivos.filter((a) => a.tipo === 'foto');
  const documentos = arquivos.filter(
    (a) =>
      a.tipo !== 'foto' &&
      `${NOME_DO_ARQUIVO[a.tipo]} ${a.nome}`.toLowerCase().includes(busca.trim().toLowerCase())
  );

  const fazer = async (acao: () => Promise<void>, feito?: string) => {
    try {
      await acao();
      if (feito) {
        toast.success(feito);
        queryClient.invalidateQueries({ queryKey: chaveDosArquivos(animalId) });
      }
    } catch (err) {
      toast.error(mensagem(err));
    }
  };
  const excluir = async (a: ArquivoDoCavalo) => {
    const foto = a.tipo === 'foto';
    if (
      await confirm({
        title: foto ? 'Excluir esta foto?' : `Excluir "${a.nome}"?`,
        description: 'O arquivo sai da ficha e não dá para recuperar.',
        confirmText: 'Excluir',
        variant: 'danger',
      })
    ) {
      await fazer(() => excluirArquivo(a), foto ? 'Foto excluída.' : 'Documento excluído.');
    }
  };

  return (
    <div className="haras-pilha">
      <section className="info-panel" aria-label="Fotos">
        <div className="haras-quadro-topo">
          <h2>Fotos</h2>
          {podeEditar && <BotaoDeFotos animalId={animalId} rotulo="Adicionar fotos" />}
        </div>
        {fotos.length === 0 ? (
          <p className="haras-vazio">{isLoading ? 'Carregando...' : 'Nenhuma foto guardada.'}</p>
        ) : (
          <ul className="haras-fotos">
            {fotos.map((f) => (
              <li key={f.id}>
                <button
                  type="button"
                  className="haras-foto-abrir"
                  title="Baixar a foto"
                  onClick={() => fazer(() => abrirArquivo(f))}
                >
                  {f.url ? (
                    <img src={f.url} alt={`Foto de ${formatDateBR(f.created_at)}`} loading="lazy" />
                  ) : (
                    'Foto indisponível'
                  )}
                </button>
                <div>
                  <span>{f.principal ? 'Principal' : formatDateBR(f.created_at)}</span>
                  {podeEditar && (
                    <span className="modern-actions">
                      {!f.principal && (
                        <button
                          type="button"
                          className="action-dot edit"
                          title="Usar como foto principal"
                          onClick={() =>
                            fazer(() => usarComoPrincipal(f.id), 'Foto principal trocada.')
                          }
                        >
                          <Star size={16} />
                        </button>
                      )}
                      <button
                        type="button"
                        className="action-dot delete"
                        title="Excluir foto"
                        onClick={() => excluir(f)}
                      >
                        <Trash2 size={16} />
                      </button>
                    </span>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </section>

      <section aria-label="Documentos">
        <div className="haras-quadro-topo">
          <h2>Documentos</h2>
          {podeEditar && (
            <button type="button" className="glass-btn secondary" onClick={() => setNovo(true)}>
              <Upload size={18} /> Adicionar documento
            </button>
          )}
        </div>
        <ModernTable
          data={documentos}
          loading={isLoading}
          columns={[
            { header: 'Documento', align: 'left' as const, accessor: (a) => a.nome },
            { header: 'Tipo', align: 'left' as const, accessor: (a) => NOME_DO_ARQUIVO[a.tipo] },
            {
              header: 'Data',
              align: 'left' as const,
              accessor: (a) =>
                a.data_documento ? formatDateBR(a.data_documento) : 'Não informada',
            },
            {
              header: 'Guardado em',
              align: 'left' as const,
              accessor: (a) => formatDateBR(a.created_at),
            },
          ]}
          actions={(a) => (
            <div className="modern-actions">
              <button
                type="button"
                className="action-dot info"
                title="Baixar"
                onClick={() => fazer(() => abrirArquivo(a))}
              >
                <Download size={18} />
              </button>
              {podeEditar && (
                <button
                  type="button"
                  className="action-dot delete"
                  title="Excluir"
                  onClick={() => excluir(a)}
                >
                  <Trash2 size={18} />
                </button>
              )}
            </div>
          )}
          emptyState={
            <EmptyState
              title={busca.trim() ? 'Nenhum documento com essa busca' : 'Nenhum documento'}
              description="Registro, DNA, exames, resenha e contratos ficam guardados aqui."
              icon={FileText}
            />
          }
        />
      </section>
      {novo && <PainelDoDocumento animalId={animalId} aoFechar={() => setNovo(false)} />}
    </div>
  );
};
