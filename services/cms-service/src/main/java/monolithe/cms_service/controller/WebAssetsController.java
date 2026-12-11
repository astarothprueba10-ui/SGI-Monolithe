package monolithe.cms_service.controller;
import lombok.RequiredArgsConstructor;
import monolithe.cms_service.service.ImagenBorradorValidador;
import org.springframework.dao.DataAccessException;
import org.springframework.http.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;
import org.springframework.web.server.ResponseStatusException;
import java.util.Set;
@RestController
@RequiredArgsConstructor
public class WebAssetsController {
 private final JdbcTemplate jdbc;
 private final ImagenBorradorValidador validator;
 private static final String S="sgi_media_proyecto_privado.";
 private static final Set<String> SLOTS=Set.of("LOGO","LOGO_CLARO","FAVICON","NOSOTROS_PORTADA","NOSOTROS_EQUIPO","CONTACTO_PORTADA","SEO_IMAGEN");
 @GetMapping("/api/public/web/activos") public ResponseEntity<String> catalog(){return query("web_activos_publicos()");}
 @GetMapping("/api/public/web/activos/{slot}") public ResponseEntity<byte[]> publicAsset(@PathVariable String slot){check(slot);return binary("web_activo_publico(?)",slot);}
 @GetMapping("/api/cms/web/activos/{slot}") public ResponseEntity<String> state(@PathVariable String slot,JwtAuthenticationToken jwt){check(slot);return query("web_activo_estado(?,?)",actor(jwt),slot);}
 @GetMapping("/api/cms/web/activos/{slot}/borrador") public ResponseEntity<byte[]> draft(@PathVariable String slot,JwtAuthenticationToken jwt){check(slot);return binary("web_activo_privado(?,?)",actor(jwt),slot);}
 @PutMapping(value="/api/cms/web/activos/{slot}/borrador",consumes=MediaType.MULTIPART_FORM_DATA_VALUE)
 public ResponseEntity<String> save(@PathVariable String slot,@RequestParam Long revisionBase,@RequestParam Long revisionEdicion,@RequestParam boolean activo,@RequestPart(value="archivo",required=false) MultipartFile file,JwtAuthenticationToken jwt){
  check(slot);byte[] bytes=null;String mime=null;
  if(activo){if(file==null||!Set.of("image/jpeg","image/png").contains(file.getContentType()))throw new IllegalArgumentException("Selecciona JPG o PNG");var validated=validator.validar(file);bytes=validated.bytes();mime=validated.mimeType();}
  return query("web_activo_guardar(?,?,?,?,CAST(? AS bytea),?,?)",actor(jwt),slot,revisionBase,revisionEdicion,bytes,mime,activo);
 }
 @DeleteMapping("/api/cms/web/activos/{slot}/borrador/{revision}") public ResponseEntity<String> discard(@PathVariable String slot,@PathVariable long revision,JwtAuthenticationToken jwt){check(slot);return query("web_activo_descartar(?,?,?)",actor(jwt),slot,revision);}
 public record Revision(Long revisionBase,Long revisionEdicion){}
 public record Restore(Long revision,Long revisionBase,Long revisionEdicion){}
 @PostMapping("/api/cms/web/activos/{slot}/publicar") public ResponseEntity<String> publish(@PathVariable String slot,@RequestBody Revision r,JwtAuthenticationToken jwt){check(slot);if(r.revisionBase()==null||r.revisionEdicion()==null)throw new IllegalArgumentException("Revisiones obligatorias");return query("web_activo_publicar(?,?,?,?)",actor(jwt),slot,r.revisionEdicion(),r.revisionBase());}
 @PostMapping("/api/cms/web/activos/{slot}/restaurar") public ResponseEntity<String> restore(@PathVariable String slot,@RequestBody Restore r,JwtAuthenticationToken jwt){check(slot);if(r.revision()==null||r.revisionBase()==null||r.revisionEdicion()==null)throw new IllegalArgumentException("Revisiones obligatorias");return query("web_activo_restaurar(?,?,?,?,?)",actor(jwt),slot,r.revision(),r.revisionBase(),r.revisionEdicion());}
 private ResponseEntity<String> query(String f,Object...args){try{return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.APPLICATION_JSON).body(jdbc.queryForObject("SELECT "+S+f+"::text",String.class,args));}catch(DataAccessException e){throw translate(e);}}
 private ResponseEntity<byte[]> binary(String f,Object...args){try{var rows=jdbc.query("SELECT datos,mime FROM "+S+f,(rs,n)->ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.parseMediaType(rs.getString("mime"))).header("X-Content-Type-Options","nosniff").body(rs.getBytes("datos")),args);return rows.isEmpty()?ResponseEntity.notFound().build():rows.getFirst();}catch(DataAccessException e){throw translate(e);}}
 private static ResponseStatusException translate(DataAccessException e){String m=e.getMostSpecificCause().getMessage();if(m!=null){if(m.contains("CMS_MEDIA_DENEGADO"))return new ResponseStatusException(HttpStatus.FORBIDDEN);if(m.contains("CMS_ACTIVO_CONFLICTO"))return new ResponseStatusException(HttpStatus.CONFLICT,"El borrador o versión pública cambió");if(m.contains("CMS_ACTIVO_INVALIDO"))return new ResponseStatusException(HttpStatus.BAD_REQUEST);}return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo gestionar el archivo");}
 private static void check(String slot){if(!SLOTS.contains(slot))throw new ResponseStatusException(HttpStatus.NOT_FOUND);}
 private static long actor(JwtAuthenticationToken jwt){try{long id=Long.parseLong(jwt.getToken().getSubject());if(id>0)return id;}catch(RuntimeException ignored){}throw new ResponseStatusException(HttpStatus.FORBIDDEN);}
}
