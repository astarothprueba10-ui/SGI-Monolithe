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
 private final monolithe.cms_service.repository.CmsVisibilidadHistorialRepository visibility;
 @GetMapping("/visibilidad")
 public List<monolithe.cms_service.entity.CmsVisibilidadHistorial> visibility(@RequestParam(defaultValue="0") int page){
  if(page<0||page>10000)throw new IllegalArgumentException("Página inválida");
  return visibility.findAllByOrderByFechaPublicacionDescIdHistorialDesc(PageRequest.of(page,20));
 }
 @GetMapping("/paginas/{idPagina}")
 public List<CmsPublicacionHistorial> list(@PathVariable Long idPagina,@RequestParam(defaultValue="0") int page){
  if(page<0||page>10000)throw new IllegalArgumentException("Página inválida");
  return repository.findByIdPaginaOrderByRevisionNuevaDesc(idPagina,PageRequest.of(page,20));
 }
}
