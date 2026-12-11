package monolithe.cms_service.controller;
import lombok.RequiredArgsConstructor;
import monolithe.cms_service.entity.CmsPublicacionHistorial;
import monolithe.cms_service.repository.CmsPublicacionHistorialRepository;
import org.springframework.data.domain.PageRequest;
import org.springframework.web.bind.annotation.*;
import java.util.List;
@RestController
@RequestMapping("/api/cms/historial")
@RequiredArgsConstructor
public class EditorialHistoryController {
 private final CmsPublicacionHistorialRepository repository;
 private final monolithe.cms_service.repository.CmsPublicacionVersionRepository versions;
 private final monolithe.cms_service.repository.CmsVisibilidadHistorialRepository visibility;
 @GetMapping("/visibilidad")
 public List<monolithe.cms_service.entity.CmsVisibilidadHistorial> visibility(@RequestParam(defaultValue="0") int page){
  if(page<0||page>10000)throw new IllegalArgumentException("Página inválida");
  return visibility.findAllByOrderByFechaPublicacionDescIdHistorialDesc(PageRequest.of(page,20));
 }
 public record RevisionPagina(Long revision,java.time.OffsetDateTime fecha){}
 @GetMapping("/paginas/{idPagina}/revision")
 public org.springframework.http.ResponseEntity<RevisionPagina> revision(@PathVariable Long idPagina){
  if(idPagina<=0)throw new IllegalArgumentException("Página inválida");
  var result=versions.findByIdPagina(idPagina).map(v->new RevisionPagina(v.getRevision(),v.getFechaActualizacion())).orElse(new RevisionPagina(0L,null));
  return org.springframework.http.ResponseEntity.ok().cacheControl(org.springframework.http.CacheControl.noStore()).body(result);
 }
 @GetMapping("/paginas/{idPagina}")
 public List<CmsPublicacionHistorial> list(@PathVariable Long idPagina,@RequestParam(defaultValue="0") int page){
  if(page<0||page>10000)throw new IllegalArgumentException("Página inválida");
  return repository.findByIdPaginaOrderByRevisionNuevaDesc(idPagina,PageRequest.of(page,20));
 }
}
