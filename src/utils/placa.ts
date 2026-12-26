/** Placa brasileira: antiga (ABC1234) ou Mercosul (ABC1D23), com ou sem hífen. Vazia é aceita. */
export const placaValida = (placa: string | null | undefined): boolean => {
  const limpa = String(placa ?? '')
    .replace(/[\s-]/g, '')
    .toUpperCase();
  return limpa === '' || /^[A-Z]{3}\d[A-Z0-9]\d{2}$/.test(limpa);
};
