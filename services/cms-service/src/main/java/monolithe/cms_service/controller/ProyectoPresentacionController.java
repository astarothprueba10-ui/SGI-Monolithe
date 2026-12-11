package monolithe.cms_service.controller;
import lombok.RequiredArgsConstructor;
import com.fasterxml.jackson.databind.JsonNode;
import org.springframework.dao.DataAccessException;
import org.springframework.http.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
@RestController
@RequestMapping("/api/cms/proyectos/{id}/presentacion")
@RequiredArgsConstructor
public class ProyectoPresentacionController {
 private final JdbcTemplate jdbc;
 private static final String P="SELECT sgi_media_proyecto_privado.";
 public record Save(Long revisionBase, Long revisionEdicion, JsonNode contenido){}
 public record Revision(Long revisionBase, Long revisionEdicion){}
 @GetMapping public ResponseEntity<String> estado(@PathVariable long id,JwtAuthenticationToken jwt){return query("presentacion_estado(?,?)",actor(jwt),id);}
 @GetMapping("/historial") public ResponseEntity<String> historial(@PathVariable long id,@RequestParam(defaultValue="0") int offset,JwtAuthenticationToken jwt){return query("presentacion_versiones(?,?,?)",actor(jwt),id,offset);}
 @PutMapping("/borrador") public ResponseEntity<String> save(@PathVariable long id,@RequestBody Save r,JwtAuthenticationToken jwt){if(r.revisionBase()==null||r.revisionEdicion()==null||r.contenido()==null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST);return query("presentacion_guardar(?,?,?,?,CAST(? AS jsonb))",actor(jwt),id,r.revisionBase(),r.revisionEdicion(),r.contenido().toString());}
 @DeleteMapping("/borrador/{revision}") public ResponseEntity<String> discard(@PathVariable long id,@PathVariable long revision,JwtAuthenticationToken jwt){return query("presentacion_descartar(?,?,?)",actor(jwt),id,revision);}
 @PostMapping("/publicar") public ResponseEntity<String> publish(@PathVariable long id,@RequestBody Revision r,JwtAuthenticationToken jwt){if(r.revisionBase()==null||r.revisionEdicion()==null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST);return query("presentacion_publicar(?,?,?,?)",actor(jwt),id,r.revisionEdicion(),r.revisionBase());}
 private ResponseEntity<String> query(String function,Object... args){
  try{return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.APPLICATION_JSON).body(jdbc.queryForObject(P+function+"::text",String.class,args));}
  catch(DataAccessException e){String msg=e.getMostSpecificCause().getMessage();if(msg!=null){if(msg.contains("CMS_MEDIA_DENEGADO"))throw new ResponseStatusException(HttpStatus.FORBIDDEN);if(msg.contains("CMS_MEDIA_PROYECTO"))throw new ResponseStatusException(HttpStatus.NOT_FOUND);if(msg.contains("CMS_PRESENTACION_CONFLICTO"))throw new ResponseStatusException(HttpStatus.CONFLICT,"El borrador o la versión pública cambiaron.");if(msg.contains("CMS_PRESENTACION_INVALIDA"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revisa los campos.");}throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo gestionar la presentación.");}
 }
 private static long actor(JwtAuthenticationToken jwt){try{long id=Long.parseLong(jwt.getToken().getSubject());if(id>0)return id;}catch(RuntimeException ignored){}throw new ResponseStatusException(HttpStatus.FORBIDDEN);}
}
