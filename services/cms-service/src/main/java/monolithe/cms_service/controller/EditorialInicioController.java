package monolithe.cms_service.controller;

import lombok.RequiredArgsConstructor;
import monolithe.cms_service.dto.CmsBorradorResponse;
import monolithe.cms_service.dto.SeccionPublicResponse;
import monolithe.cms_service.entity.Seccion;
import monolithe.cms_service.exception.ResourceNotFoundException;
import monolithe.cms_service.repository.CmsPublicacionVersionRepository;
import monolithe.cms_service.repository.SeccionRepository;
import monolithe.cms_service.service.CmsBorradorService;
import monolithe.cms_service.service.ContenidoPublicService;
import monolithe.cms_service.service.PaginaService;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import java.time.OffsetDateTime;
import java.util.List;

@RestController
@RequiredArgsConstructor
public class EditorialInicioController {
 private final PaginaService paginas;
 private final SeccionRepository secciones;
 private final CmsBorradorService borradores;
 private final CmsPublicacionVersionRepository versiones;
 private final ContenidoPublicService contenido;
 public record Editor(Long id,List<Seccion> sections,List<CmsBorradorResponse> drafts,long revision,OffsetDateTime fecha){}
 public record Publicado(String codigo,long revision,List<SeccionPublicResponse> secciones){}
 @GetMapping("/api/cms/editorial/inicio")
 @Transactional(readOnly=true,isolation=Isolation.REPEATABLE_READ)
 public ResponseEntity<Editor> editor(JwtAuthenticationToken jwt){
  long actor;
  try{actor=Long.parseLong(jwt.getToken().getSubject());if(actor<=0)throw new NumberFormatException();}
  catch(RuntimeException ex){throw new org.springframework.web.server.ResponseStatusException(org.springframework.http.HttpStatus.FORBIDDEN);}
  var pagina=paginas.buscarPorCodigo("INICIO").orElseThrow(()->new ResourceNotFoundException("Inicio no disponible"));
  var version=versiones.findByIdPagina(pagina.getIdPagina());
  var propias=borradores.listarPropios(actor).stream().filter(d->pagina.getIdPagina().equals(d.getIdPagina())).map(CmsBorradorResponse::desde).toList();
  return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new Editor(pagina.getIdPagina(),secciones.findByIdPaginaAndActivoTrueOrderByOrdenAsc(pagina.getIdPagina()),propias,version.map(v->v.getRevision()).orElse(0L),version.map(v->v.getFechaActualizacion()).orElse(null)));
 }
 @GetMapping("/api/public/paginas/editorial/inicio")
 @Transactional(readOnly=true,isolation=Isolation.REPEATABLE_READ)
 public ResponseEntity<Publicado> publicado(){
  var pagina=contenido.obtenerEditorialInicio();
  var revision=versiones.findByIdPagina(pagina.getIdPagina()).map(v->v.getRevision()).orElse(0L);
  return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new Publicado("INICIO",revision,pagina.getSecciones()));
 }
}
