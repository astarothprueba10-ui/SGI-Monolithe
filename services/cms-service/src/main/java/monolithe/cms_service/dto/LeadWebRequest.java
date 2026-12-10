package monolithe.cms_service.dto;

import jakarta.validation.constraints.*;
import java.util.UUID;

public record LeadWebRequest(
    @NotNull UUID idSolicitud,
    @NotBlank @Size(min=2,max=120) @Pattern(regexp="\\p{L}[\\p{L}\\p{M}]*(?: +\\p{L}[\\p{L}\\p{M}]*)*") String nombre,
    @NotBlank @Pattern(regexp="9[0-9]{8}") String telefono,
    @Positive Long idProyecto,
    @NotNull @AssertTrue Boolean autorizaContacto,
    @Size(max=100) String utmOrigen,
    @Size(max=100) String utmMedio,
    @Size(max=150) String utmCampana,
    @Size(max=150) String utmContenido,
    @Size(max=150) String utmTermino,
    @Positive Long idLote
) {}
