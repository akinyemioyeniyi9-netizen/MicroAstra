package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
import java.io.File
class LaboratoryRecordTest{
    private fun item(id:String,instrument:Instrument,time:Long)=Observation(id,instrument,time,File("unused"))
    @Test fun historyFiltersAndSorts(){
        val a=item("a",Instrument.Microscope,10);val b=item("b",Instrument.Telescope,20);val c=item("c",Instrument.Microscope,10)
        assertEquals(listOf(b,a,c),LaboratoryRecord.history(listOf(c,a,b),LaboratoryFilter.ALL))
        assertEquals(listOf(a,c),LaboratoryRecord.history(listOf(c,a,b),LaboratoryFilter.MICROSCOPE))
        assertEquals(listOf(b),LaboratoryRecord.history(listOf(c,a,b),LaboratoryFilter.TELESCOPE))
    }
    @Test fun boundedNote(){
        assertEquals(500,LaboratoryRecord.boundedNote("a".repeat(501)).length)
        assertEquals("a".repeat(499),LaboratoryRecord.boundedNote("a".repeat(499)+"😀"))
        assertEquals("😀",LaboratoryRecord.boundedNote("😀"))
    }
    @Test fun reportExplicitlyUnverified(){
        val a=item("a",Instrument.Microscope,10)
        val report=LaboratoryRecord.report(a,"My note")
        assertTrue(report.startsWith("DRAFT — NOT A VALIDATED SCIENTIFIC REPORT"))
        assertTrue(report.contains("capture provenance unverified"))
        assertTrue(report.contains("Scientific measurements: unavailable"))
        assertTrue(report.endsWith("My note"))
        assertEquals(report,LaboratoryRecord.report(a,"My note"))
        assertFalse(report.contains("unused"))
    }
}
