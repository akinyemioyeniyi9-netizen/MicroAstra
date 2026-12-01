package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
class MicroscopyEvidenceTest {
    @Test fun allOperationsStayRestricted(){for(op in MicroscopyOperation.entries)assertFalse(MicroscopyReadiness.available(op))}
    @Test fun measurementNeedsScaleAndFocus(){val missing=MicroscopyReadiness.missing(MicroscopyOperation.MEASUREMENT,MicroscopyEvidence());assertTrue(missing.contains("Known-scale reference"));assertTrue(missing.contains("Focus evidence"));assertTrue(missing.contains("Uncertainty evidence"))}
    @Test fun allPresentIsStillUnverified(){val v=EvidenceState.PRESENT_UNVERIFIED;val e=MicroscopyEvidence(v,v,v,v,v,v,v);for(op in MicroscopyOperation.entries){assertTrue(MicroscopyReadiness.missing(op,e).isEmpty());assertFalse(MicroscopyReadiness.available(op))}}
    @Test fun threeDNeedsViewsAndResolution(){val missing=MicroscopyReadiness.missing(MicroscopyOperation.MICROSTRUCTURE_3D,MicroscopyEvidence());assertTrue(missing.contains("Multiple views or focus-plane evidence"));assertTrue(missing.contains("Resolved structure evidence"))}
    @Test fun notesBounded(){assertEquals(500,MicroscopyNote.bounded("a".repeat(700)).length);assertEquals(499,MicroscopyNote.bounded("a".repeat(499)+"😀").length);assertEquals("test",MicroscopyNote.bounded("test"))}
}
