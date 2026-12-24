/** Escolhe o que carregar: a página do site para o visitante, o sistema para o resto. */
import {
  abertoPeloIcone,
  abrePaginaNova,
  guardarPaginaGravada,
  temSessaoGuardada,
} from './lib/visitante';

// quem abre pelo ícone do celular já é cliente: vai para o login, não para a página de vendas
if (window.location.pathname === '/' && abertoPeloIcone() && !temSessaoGuardada()) {
  window.history.replaceState(null, '', '/login');
  document.getElementById('root')!.innerHTML = '';
}

if (abrePaginaNova(window.location.pathname)) {
  void import('./visitante');
} else {
  guardarPaginaGravada();
  void import('./aplicativo');
}
