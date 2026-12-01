import unittest
from historical_evidence import verify_historical

class HistoricalEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.coords = ["example:old:1", "example:other:1"]
        self.records = [{"coordinate":self.coords[0], "licenses":[]}, {"coordinate":self.coords[1], "licenses":[{"name":"Test"}]}]
        self.findings = [{"coordinate":self.coords[0], "id":"TEST-1"}]
        self.expected = {"coordinates":self.coords[:], "missing_licence_metadata":[self.coords[0]], "advisory_matches":[[self.coords[0],"TEST-1"]]}
    def test_known_adverse_evidence(self):
        verify_historical(self.expected,self.coords,self.records,self.findings)
    def test_additional_advisory_rejected(self):
        with self.assertRaises(ValueError):
            verify_historical(self.expected,self.coords,self.records,self.findings+[{"coordinate":self.coords[1],"id":"TEST-2"}])
    def test_missing_advisory_rejected(self):
        with self.assertRaises(ValueError):
            verify_historical(self.expected,self.coords,self.records,[])
    def test_retrieval_failure_rejected(self):
        self.records[0]["error"]=["network failure"]
        with self.assertRaises(ValueError):
            verify_historical(self.expected,self.coords,self.records,self.findings)
    def test_graph_drift_rejected(self):
        with self.assertRaises(ValueError):
            verify_historical(self.expected,self.coords+["example:new:1"],self.records,self.findings)
    def test_licence_drift_rejected(self):
        self.records[0]["licenses"]=[{"name":"Changed"}]
        with self.assertRaises(ValueError):
            verify_historical(self.expected,self.coords,self.records,self.findings)
if __name__=="__main__":
    unittest.main()
