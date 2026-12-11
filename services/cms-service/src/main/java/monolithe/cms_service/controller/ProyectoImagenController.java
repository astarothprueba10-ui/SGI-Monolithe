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
import java.io.*;
import java.awt.*;
import java.awt.image.BufferedImage;
import javax.imageio.ImageIO;
import java.util.Map;

@RestController
@RequiredArgsConstructor
public class ProyectoImagenController {
    private final JdbcTemplate jdbc;
    private final ImagenBorradorValidador validador;
    private static final String SCHEMA="sgi_media_proyecto_privado.";

    @GetMapping("/api/cms/proyectos/galeria/catalogo")
    public java.util.List<Map<String,Object>> catalogo(){
       return jdbc.queryForList("SELECT id_proyecto AS \"idProyecto\",codigo,nombre FROM public.inm_proyectos WHERE activo ORDER BY CASE WHEN codigo='PROY-001' THEN 0 ELSE 1 END,nombre");
    }
    @GetMapping(value="/api/public/proyectos/{proyecto}/imagenes",produces=MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<String> publicas(@PathVariable Long proyecto){return lista(proyecto,null);}
    @GetMapping(value="/api/cms/proyectos/{proyecto}/imagenes",produces=MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<String> administradas(@PathVariable Long proyecto,JwtAuthenticationToken jwt){return lista(proyecto,actor(jwt));}
    @GetMapping("/api/public/proyectos/{proyecto}/imagenes/{imagen}")
    public ResponseEntity<byte[]> publica(@PathVariable Long proyecto,@PathVariable Long imagen){return imagen(proyecto,imagen,null);}
    @GetMapping("/api/cms/proyectos/{proyecto}/imagenes/{imagen}")
    public ResponseEntity<byte[]> privada(@PathVariable Long proyecto,@PathVariable Long imagen,JwtAuthenticationToken jwt){return imagen(proyecto,imagen,actor(jwt));}

    @PostMapping(value="/api/cms/proyectos/{proyecto}/imagenes",consumes=MediaType.MULTIPART_FORM_DATA_VALUE)
    public ResponseEntity<Map<String,Long>> publicar(@PathVariable Long proyecto,@RequestParam String categoria,
       @RequestParam String titulo,@RequestParam(defaultValue="") String detalle,@RequestParam String tipo,
       @RequestParam(defaultValue="1") Integer orden,@RequestPart("archivo") MultipartFile archivo,JwtAuthenticationToken jwt){
       if(!java.util.Set.of("GALERIA","AREA").contains(categoria)||!java.util.Set.of("FOTO","RENDER").contains(tipo)
          ||titulo.isBlank()||titulo.length()>120||detalle.length()>240||orden<1||orden>1000)
          throw new IllegalArgumentException("Revisa el título, la categoría, el tipo y el orden.");
       if(!java.util.Set.of("image/jpeg","image/png").contains(archivo.getContentType()))
          throw new IllegalArgumentException("Selecciona una imagen JPG o PNG.");
       byte[] bytes=normalizar(validador.validar(archivo).bytes());
       try{
          Long id=jdbc.queryForObject("SELECT "+SCHEMA+"guardar(?, ?, ?, ?, ?, ?, ?, ?)",Long.class,actor(jwt),proyecto,categoria,titulo.trim(),detalle.trim(),tipo,orden,bytes);
          return ResponseEntity.status(HttpStatus.CREATED).body(Map.of("id",id));
       }catch(DataAccessException e){throw traducir(e);}
    }
    @GetMapping("/api/public/proyectos/{proyecto}/galeria-estado")
    public ResponseEntity<String> estadoGaleria(@PathVariable Long proyecto){
       String json=jdbc.queryForObject("SELECT "+SCHEMA+"estado_galeria(?)::text",String.class,proyecto);
       return json==null?ResponseEntity.notFound().build():ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.APPLICATION_JSON).body(json);
    }
    @GetMapping("/api/cms/proyectos/{proyecto}/imagenes-historial")
    public ResponseEntity<String> versiones(@PathVariable Long proyecto,@RequestParam(defaultValue="0") int offset,JwtAuthenticationToken jwt){
       try{return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.APPLICATION_JSON).body(jdbc.queryForObject("SELECT "+SCHEMA+"versiones_imagen(?,?,?)::text",String.class,actor(jwt),proyecto,offset));}catch(DataAccessException e){throw traducir(e);}
    }
    @PatchMapping(value="/api/cms/proyectos/{proyecto}/imagenes/{imagen}",consumes=MediaType.MULTIPART_FORM_DATA_VALUE)
    public ResponseEntity<Map<String,Boolean>> editar(@PathVariable Long proyecto,@PathVariable Long imagen,@RequestParam Long revision,@RequestParam String categoria,@RequestParam String titulo,@RequestParam(defaultValue="") String detalle,@RequestParam String tipo,@RequestParam Integer orden,@RequestPart(value="archivo",required=false) MultipartFile archivo,JwtAuthenticationToken jwt){
       if(!java.util.Set.of("GALERIA","AREA").contains(categoria)||!java.util.Set.of("FOTO","RENDER").contains(tipo)||titulo.isBlank()||titulo.length()>120||detalle.length()>240||orden<1||orden>1000)throw new IllegalArgumentException("Revisa los datos de la imagen");
       byte[] bytes=null;
       if(archivo!=null&&!archivo.isEmpty()){if(!java.util.Set.of("image/jpeg","image/png").contains(archivo.getContentType()))throw new IllegalArgumentException("Selecciona JPG o PNG");bytes=normalizar(validador.validar(archivo).bytes());}
       try{Boolean ok=jdbc.queryForObject("SELECT "+SCHEMA+"editar_imagen(?,?,?,?,?,?,?,?,?,CAST(? AS bytea))",Boolean.class,actor(jwt),proyecto,imagen,revision,categoria,titulo.trim(),detalle.trim(),tipo,orden,bytes);return ResponseEntity.ok(Map.of("actualizado",Boolean.TRUE.equals(ok)));}catch(DataAccessException e){throw traducir(e);}
    }
    public record Orden(String categoria,tools.jackson.databind.JsonNode items){}
    @PostMapping("/api/cms/proyectos/{proyecto}/imagenes/reordenar")
    public ResponseEntity<Map<String,Boolean>> ordenar(@PathVariable Long proyecto,@RequestBody Orden r,JwtAuthenticationToken jwt){
       if(r.categoria()==null||r.items()==null)throw new IllegalArgumentException("Categoría y orden obligatorios");
       try{Boolean ok=jdbc.queryForObject("SELECT "+SCHEMA+"reordenar_imagenes(?,?,?,CAST(? AS jsonb))",Boolean.class,actor(jwt),proyecto,r.categoria(),r.items().toString());return ResponseEntity.ok(Map.of("ordenado",Boolean.TRUE.equals(ok)));}catch(DataAccessException e){throw traducir(e);}
    }
    public record Restore(Long revision,Long revisionActual){}
    @PostMapping("/api/cms/proyectos/{proyecto}/imagenes/{imagen}/restaurar")
    public ResponseEntity<Map<String,Boolean>> restaurar(@PathVariable Long proyecto,@PathVariable Long imagen,@RequestBody Restore r,JwtAuthenticationToken jwt){
       if(r.revision()==null||r.revisionActual()==null)throw new IllegalArgumentException("Revisiones obligatorias");
       try{Boolean ok=jdbc.queryForObject("SELECT "+SCHEMA+"restaurar_imagen(?,?,?,?,?)",Boolean.class,actor(jwt),proyecto,imagen,r.revision(),r.revisionActual());return ResponseEntity.ok(Map.of("restaurado",Boolean.TRUE.equals(ok)));}catch(DataAccessException e){throw traducir(e);}
    }
    @DeleteMapping("/api/cms/proyectos/{proyecto}/imagenes/{imagen}")
    public ResponseEntity<Map<String,Boolean>> quitar(@PathVariable Long proyecto,@PathVariable Long imagen,JwtAuthenticationToken jwt){
       try{
          Boolean ok=jdbc.queryForObject("SELECT "+SCHEMA+"quitar(?, ?, ?)",Boolean.class,actor(jwt),proyecto,imagen);
          if(!Boolean.TRUE.equals(ok))return ResponseEntity.notFound().build();
          return ResponseEntity.ok(Map.of("eliminado",true));
       }catch(DataAccessException e){throw traducir(e);}
    }
    private ResponseEntity<String> lista(Long proyecto,Long actor){
       try{
          String json=jdbc.queryForObject("SELECT "+SCHEMA+"listar(CAST(? AS bigint),CAST(? AS bigint))::text",String.class,proyecto,actor);
          if(json==null)return ResponseEntity.notFound().build();
          return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.APPLICATION_JSON).body(json);
       }catch(DataAccessException e){throw traducir(e);}
    }
    private ResponseEntity<byte[]> imagen(Long proyecto,Long imagen,Long actor){
       try{
          byte[] bytes=jdbc.queryForObject("SELECT "+SCHEMA+"obtener(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint))",byte[].class,proyecto,imagen,actor);
          if(bytes==null)return ResponseEntity.notFound().build();
          return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.IMAGE_JPEG).header("X-Content-Type-Options","nosniff").body(bytes);
       }catch(DataAccessException e){throw traducir(e);}
    }
    static byte[] normalizar(byte[] bytes){
       try{
          BufferedImage source=ImageIO.read(new ByteArrayInputStream(bytes));
          if(source==null)throw new IllegalArgumentException("Imagen inválida");
          double scale=Math.min(1,1600.0/Math.max(source.getWidth(),source.getHeight()));
          BufferedImage target=new BufferedImage(Math.max(1,(int)(source.getWidth()*scale)),Math.max(1,(int)(source.getHeight()*scale)),BufferedImage.TYPE_INT_RGB);
          Graphics2D g=target.createGraphics();
          try{g.setColor(Color.WHITE);g.fillRect(0,0,target.getWidth(),target.getHeight());g.setRenderingHint(RenderingHints.KEY_INTERPOLATION,RenderingHints.VALUE_INTERPOLATION_BILINEAR);g.drawImage(source,0,0,target.getWidth(),target.getHeight(),null);}finally{g.dispose();}
          ByteArrayOutputStream out=new ByteArrayOutputStream();
          if(!ImageIO.write(target,"jpeg",out)||out.size()>1572864)throw new IllegalArgumentException("La imagen optimizada es demasiado grande.");
          return out.toByteArray();
       }catch(IOException e){throw new IllegalArgumentException("No se pudo procesar la imagen",e);}
    }
    private static Long actor(JwtAuthenticationToken jwt){
       try{long id=Long.parseLong(jwt.getToken().getSubject());if(id<=0)throw new NumberFormatException();return id;}catch(NumberFormatException e){throw new ResponseStatusException(HttpStatus.FORBIDDEN);}
    }
    private static ResponseStatusException traducir(DataAccessException e){
       String m=e.getMostSpecificCause().getMessage();
       if(m!=null&&m.contains("CMS_MEDIA_DENEGADO"))return new ResponseStatusException(HttpStatus.FORBIDDEN);
       if(m!=null&&m.contains("CMS_MEDIA_PROYECTO"))return new ResponseStatusException(HttpStatus.NOT_FOUND);
       if(m!=null&&m.contains("CMS_MEDIA_CONFLICTO"))return new ResponseStatusException(HttpStatus.CONFLICT,"La imagen cambió. Recarga la galería.");
       if(m!=null&&m.contains("CMS_MEDIA_LIMITE"))return new ResponseStatusException(HttpStatus.CONFLICT,"Máximo 12 imágenes por categoría.");
       return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo gestionar la galería.");
    }
}
