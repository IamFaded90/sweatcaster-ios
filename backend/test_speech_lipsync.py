import base64
import json
import subprocess
import unittest
from unittest.mock import patch
from sweatcaster import speech_lipsync as lip

class LipSyncTests(unittest.TestCase):
    def test_invalid_cues_and_overlap_are_discarded(self):
        for value in [None, "", "AB", "Q", 5]:
            self.assertEqual(lip.valid_cues({"mouthCues":[dict(start=0,end=1,value=value)]}),[])
        for start,end in [(float("nan"),1),(1,0),(0,91),(-1,0)]:
            self.assertEqual(lip.valid_cues({"mouthCues":[dict(start=start,end=end,value="A")]}),[])
        self.assertEqual(lip.valid_cues({"mouthCues":[dict(start=0,end=1,value="A"),dict(start=.5,end=2,value="D")]}),[])
    def test_opt_in_and_missing_install_keep_speech(self):
        original={"audio":base64.b64encode(b"sound").decode()}
        self.assertIs(lip.annotate(original),original)
        with patch.object(lip,"executable",return_value=None):
            self.assertIs(lip.annotate(original,True),original)
    def test_cues_have_no_private_temp_paths_and_audio_is_preserved(self):
        original={"audio":base64.b64encode(b"sound").decode(),"mime":"audio/wav"}
        cues=[dict(start=0,end=.2,value="X"),dict(start=.2,end=.8,value="D")]
        done=subprocess.CompletedProcess([],0,stdout=json.dumps({"metadata":{"soundFile":"private.wav"},"mouthCues":cues}).encode())
        with patch.object(lip,"executable",return_value="rhubarb"),patch.object(lip.shutil,"which",return_value="ffmpeg"),patch.object(lip.subprocess,"run",return_value=done) as run:
            result=lip.annotate(original,True)
            self.assertEqual(result,{**original,"mouthCues":cues})
            self.assertIn("phonetic",run.call_args.args[0])
            self.assertNotIn("shell",run.call_args.kwargs)
    def test_timeout_never_breaks_speech(self):
        original={"audio":base64.b64encode(b"sound").decode()}
        with patch.object(lip,"executable",return_value="rhubarb"),patch.object(lip.shutil,"which",return_value="ffmpeg"),patch.object(lip.subprocess,"run",side_effect=subprocess.TimeoutExpired("rhubarb",8)):
            self.assertIs(lip.annotate(original,True),original)
if __name__=="__main__": unittest.main()
