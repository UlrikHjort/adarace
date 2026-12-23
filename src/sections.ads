--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
--  A circuit in sections, to practise a piece at a time.  They are about
--  1.8 km each and meet on the straights, so that no corner is cut in two.
--  All of it is about the road now loaded in Track.

package Sections is

   Most : constant := 16;
   subtype Section_Id is Positive range 1 .. Most;

   type Bests is array (Section_Id) of Float;   --  seconds, 0: none yet

   function Count return Natural;
   --  0 on a rally stage

   function From (K : Section_Id) return Float;
   function Upto (K : Section_Id) return Float;
   --  Metres from the start line; the last ends at the line, Track.Length

   function Label (K : Section_Id) return String;
   --  "4: 5.2 - 7.0 km"

   function Load (File : String) return Bests;
   procedure Save (File : String; B : Bests);

end Sections;
