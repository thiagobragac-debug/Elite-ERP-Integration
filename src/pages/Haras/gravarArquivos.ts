import { supabase } from '../../lib/supabase';
import { erroDoHaras } from './erroDoHaras';
import { BALDE_DOS_ARQUIVOS, type ArquivoDoCavalo, type TipoDeArquivo } from './useFichaDoCavalo';

const MAX_BYTES = 10 * 1024 * 1024;
const LADO_MAIOR = 1600;
const TIPOS_OK = ['application/pdf', 'image/jpeg', 'image/png', 'image/webp'];

const nomeSeguro = (n: string) =>
  n
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^A-Za-z0-9._-]+/g, '_')
    .slice(-80);

/** Foto de celular passa de 5 MB e a ficha demoraria a abrir no pasto. Se não der para reduzir, vai a original. */
const reduzirFoto = async (arquivo: File): Promise<File> => {
  try {
    const imagem = await createImageBitmap(arquivo, { imageOrientation: 'from-image' });
    const escala = Math.min(1, LADO_MAIOR / Math.max(imagem.width, imagem.height));
    if (escala === 1 && arquivo.size < 1024 * 1024 && TIPOS_OK.includes(arquivo.type)) {
      return arquivo;
    }
    const tela = document.createElement('canvas');
    tela.width = Math.round(imagem.width * escala);
    tela.height = Math.round(imagem.height * escala);
    tela.getContext('2d')?.drawImage(imagem, 0, 0, tela.width, tela.height);
    const menor = await new Promise<Blob | null>((ok) => {
      tela.toBlob(ok, 'image/jpeg', 0.85);
    });
    return menor
      ? new File([menor], `${arquivo.name.replace(/\.\w+$/, '')}.jpg`, { type: 'image/jpeg' })
      : arquivo;
  } catch {
    return arquivo;
  }
};

/** Por que este papel não pode ser guardado, ou null. */
export const erroDoArquivo = (arquivo: File): string | null =>
  !TIPOS_OK.includes(arquivo.type)
    ? 'Envie PDF ou foto (JPG, PNG ou WEBP).'
    : arquivo.size > MAX_BYTES
      ? `"${arquivo.name}" passa de 10 MB.`
      : null;

/** Sobe para a pasta do animal ou da compra e devolve o caminho. */
const subir = async (conta: string, pasta: string, arquivo: File): Promise<string> => {
  const caminho = `${conta}/${pasta}/${crypto.randomUUID()}_${nomeSeguro(arquivo.name)}`;
  const envio = await supabase.storage
    .from(BALDE_DOS_ARQUIVOS)
    .upload(caminho, arquivo, { contentType: arquivo.type });
  if (envio.error) {
    throw new Error('O arquivo não foi enviado. Confira o sinal e tente de novo.');
  }
  return caminho;
};

export const enviarArquivo = async (
  conta: string,
  animalId: string,
  original: File,
  tipo: TipoDeArquivo,
  dataDoDocumento?: string
): Promise<void> => {
  const arquivo = tipo === 'foto' ? await reduzirFoto(original) : original;
  if (tipo === 'foto' && (!TIPOS_OK.includes(arquivo.type) || arquivo.type === 'application/pdf')) {
    throw new Error('Envie foto JPG, PNG ou WEBP.');
  }
  const erro = erroDoArquivo(arquivo);
  if (erro) {
    throw new Error(erro);
  }
  const caminho = await subir(conta, animalId, arquivo);
  const { error } = await supabase.from('animais_arquivos').insert({
    tenant_id: conta,
    animal_id: animalId,
    tipo,
    nome: arquivo.name.slice(-200),
    caminho,
    tamanho: arquivo.size,
    mime: arquivo.type,
    data_documento: dataDoDocumento || null,
  });
  if (error) {
    await supabase.storage.from(BALDE_DOS_ARQUIVOS).remove([caminho]); // não deixa arquivo solto
    throw new Error('O arquivo não foi guardado na ficha. Tente de novo.');
  }
};

/** Nota fiscal ou laudo de um embrião comprado. O arquivo trocado é apagado. */
export const guardarDocumentoDaCompra = async (
  conta: string,
  compraId: string,
  tipo: 'nota' | 'laudo',
  arquivo: File
): Promise<void> => {
  const erro = erroDoArquivo(arquivo);
  if (erro) {
    throw new Error(erro);
  }
  const caminho = await subir(conta, compraId, arquivo);
  const { data: antigo, error } = await supabase.rpc('haras_compra_documento', {
    p_id: compraId,
    p_tipo: tipo,
    p_nome: arquivo.name.slice(-200),
    p_caminho: caminho,
  });
  const sobra = error ? caminho : (antigo as string | null);
  if (sobra) {
    await supabase.storage.from(BALDE_DOS_ARQUIVOS).remove([sobra]);
  }
  if (error) {
    throw new Error(erroDoHaras(error));
  }
};

export const excluirArquivo = async (a: ArquivoDoCavalo): Promise<void> => {
  const { data, error } = await supabase
    .from('animais_arquivos')
    .delete()
    .eq('id', a.id)
    .select('id');
  if (error || !data?.length) {
    throw new Error('O arquivo não foi excluído. Atualize a tela e tente de novo.');
  }
  await supabase.storage.from(BALDE_DOS_ARQUIVOS).remove([a.caminho]);
};

export const abrirArquivo = async (a: Pick<ArquivoDoCavalo, 'caminho' | 'nome'>): Promise<void> => {
  const { data, error } = await supabase.storage
    .from(BALDE_DOS_ARQUIVOS)
    .createSignedUrl(a.caminho, 60, { download: a.nome });
  if (error || !data?.signedUrl) {
    throw new Error('Não foi possível abrir o arquivo.');
  }
  window.open(data.signedUrl, '_blank', 'noopener');
};

export const usarComoPrincipal = async (id: string): Promise<void> => {
  const { error } = await supabase.rpc('haras_foto_principal', { p_arquivo: id });
  if (error) {
    throw new Error(error.message);
  }
};
